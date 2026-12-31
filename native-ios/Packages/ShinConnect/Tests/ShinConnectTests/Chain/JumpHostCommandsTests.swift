import Foundation
import ShinConnect
import ShinModels
import XCTest

final class JumpHostCommandsTests: XCTestCase {
    private let ed25519Key = "AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
    private let control = "ssh -o BatchMode=yes -o ControlMaster=auto -o ControlPath=~/.ssh/shinphony-cm-%C -o ControlPersist=120"
    private let users = [
        #"DESKTOP-EXAMPLE1\alice"#: #"'DESKTOP-EXAMPLE1\alice'"#,
        "First Last": "'First Last'",
        "a$b": "'a$b'",
        "o'neil": #"'o'"'"'neil'"#,
    ]

    private func target(host: String = "workstation.example", port: Int = 22, username: String? = "alice") -> JumpHostTarget {
        JumpHostTarget(host: host, port: port, username: username, jumpName: "Gateway")
    }

    private func classify(_ stderr: String, exitCode: Int32? = nil) -> JumpTargetFailure {
        JumpTargetFailure.classify(stderr: stderr, exitCode: exitCode)
    }

    func testQuotesSpacesQuotesDollarsAndNewlinesForOneShell() throws {
        XCTAssertEqual(PosixShell.quote("plain"), "'plain'")
        XCTAssertEqual(PosixShell.quote("a b"), "'a b'")
        XCTAssertEqual(PosixShell.quote("it's"), #"'it'"'"'s'"#)
        XCTAssertEqual(PosixShell.quote("$HOME `id`"), "'$HOME `id`'")
        XCTAssertEqual(PosixShell.quote("one\ntwo"), "'one\ntwo'")
        XCTAssertEqual(PosixShell.quote(""), "''")
        XCTAssertEqual(PosixShell.quote("日本語 ✓"), "'日本語 ✓'")
    }

    func testEachUserIsOneQuotedWordBeforeHost() throws {
        for (user, quoted) in users {
            let t = target(username: user)
            XCTAssertEqual(t.shellDestination, "\(quoted)@workstation.example")
            XCTAssertTrue(try t.shellCommand().hasSuffix(" \(quoted)@workstation.example"))
            XCTAssertTrue(try t.sidebandCommand("true").contains(" -- \(quoted)@workstation.example "))
            XCTAssertTrue(try t.sftpCommand().hasSuffix(" -s -- \(quoted)@workstation.example sftp"))
            XCTAssertTrue(try t.forwardCommand(host: "db.example", port: 5432).hasSuffix(" \(quoted)@workstation.example"))
            XCTAssertEqual(t.destination, "\(user)@workstation.example")
        }
    }

    #if os(macOS)
    func testAPosixShellReadsTheDestinationBackUnchanged() throws {
        func echo(_ word: String) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "printf %s \(word)"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        for user in users.keys {
            let word = target(username: user).shellDestination
            XCTAssertEqual(try echo(word), "\(user)@workstation.example", word)
        }
        XCTAssertEqual(try echo(target(host: "fe80::1", username: #"PC\me"#).shellDestination), #"PC\me@[fe80::1]"#)
    }
    #endif

    func testSafeNamesStayReadable() throws {
        XCTAssertEqual(PosixShell.word("alice"), "alice")
        XCTAssertEqual(PosixShell.word("first.last-2@corp"), "first.last-2@corp")
        XCTAssertEqual(PosixShell.word("[fe80::1]"), "'[fe80::1]'")
    }

    func testShellKeepsTheStartupCommandQuotedForTheTargetShell() throws {
        XCTAssertEqual(
            try target().shellCommand(startupCommand: "cd /tmp/my dir && exec ${SHELL:-/bin/sh} -l"),
            "ssh -tt -o BatchMode=yes -o ServerAliveInterval=30 -- alice@workstation.example "
                + "'cd /tmp/my dir && exec ${SHELL:-/bin/sh} -l'"
        )
        XCTAssertEqual(
            try target().shellCommand(),
            "ssh -tt -o BatchMode=yes -o ServerAliveInterval=30 -- alice@workstation.example"
        )
    }

    func testSidebandUsesBatchModeAndAControlMasterWithoutQuotes() throws {
        let built = try target(port: 2222).sidebandCommand("printf 'hi' && tmux display -p '#{pane_id}'")
        XCTAssertEqual(
            built,
            "\(control) -p 2222 -- alice@workstation.example "
                + #"'printf '"'"'hi'"'"' && tmux display -p '"'"'#{pane_id}'"'"''"#
        )
        XCTAssertFalse(built.contains("'~/.ssh"))
    }

    func testAnEmptyUsernameAndIPv6LetTheJumpHostDecide() throws {
        XCTAssertEqual(target(username: nil).destination, "workstation.example")
        XCTAssertEqual(target(username: "").destination, "workstation.example")
        XCTAssertEqual(target(host: "fe80::1", username: nil).displayAddress, "[fe80::1]")
        XCTAssertEqual(target(host: "fe80::1", port: 2200).displayAddress, "alice@[fe80::1]:2200")
        XCTAssertEqual(target(username: "").shellDestination, "workstation.example")
    }

    func testKeyscanRunsOnTheJumpHostForTheTarget() throws {
        XCTAssertEqual(try target(port: 2222).keyscanCommand(), "ssh-keyscan -T 5 -p 2222 -- workstation.example 2>/dev/null")
    }

    func testSFTPAsksTheTargetForItsSftpSubsystem() throws {
        XCTAssertEqual(try target().sftpCommand(), "\(control) -s -- alice@workstation.example sftp")
        XCTAssertEqual(try target(port: 2222, username: "").sftpCommand(), "\(control) -p 2222 -s -- workstation.example sftp")
    }

    func testForwardingIsOneWStreamThroughTheJumpHost() throws {
        XCTAssertEqual(
            try target().forwardCommand(host: "127.0.0.1", port: 3000),
            "\(control) -W 127.0.0.1:3000 -- alice@workstation.example"
        )
        XCTAssertTrue(try target(port: 2222).forwardCommand(host: "db.example", port: 5432)
            .contains("-p 2222 -W db.example:5432 -- alice@workstation.example"))
        XCTAssertTrue(try target().forwardCommand(host: "fe80::1", port: 22).contains("-W '[fe80::1]:22' "))
    }

    func testAUnixSocketUsesTheTargetsOwnStreamTool() throws {
        XCTAssertEqual(
            try target().unixForwardCommand(path: "/Users/alice/Library/Application Support/rex.sock", tool: .netcat),
            "\(control) -- alice@workstation.example 'nc -U "
                + #"'"'"'/Users/alice/Library/Application Support/rex.sock'"'"''"#
        )
        let socat = try target().unixForwardCommand(path: "/tmp/it's.sock", tool: .socat)
        XCTAssertTrue(socat.contains("socat - UNIX-CONNECT:"))
        XCTAssertTrue(socat.contains("s.sock'"))
        XCTAssertTrue(socat.contains(#"'"'"'"#))
        XCTAssertTrue(JumpHostTarget.unixForwardToolCommand.contains("command -v socat"))
        XCTAssertEqual(UnixForwardTool(probeOutput: "nc\n"), .netcat)
        XCTAssertEqual(UnixForwardTool(probeOutput: "socat\n"), .socat)
        XCTAssertNil(UnixForwardTool(probeOutput: ""))
    }

    func testReportsTheSHA256OfTheFirstScannedKey() throws {
        XCTAssertEqual(
            JumpHostTarget.fingerprint(keyscanOutput: "# workstation.example:22 SSH-2.0-OpenSSH_9.8\n"
                + "workstation.example ssh-ed25519 \(ed25519Key)\n"),
            "SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"
        )
        XCTAssertNil(JumpHostTarget.fingerprint(keyscanOutput: ""))
        XCTAssertNil(JumpHostTarget.fingerprint(keyscanOutput: "# only a comment"))
        XCTAssertNil(JumpHostTarget.fingerprint(keyscanOutput: "host ssh-ed25519 not-base64!"))
    }

    func testBatchModeRefusalIsActionableAndNamesTheAlternative() throws {
        let failure = classify("alice@workstation.example: Permission denied (publickey).")
        XCTAssertEqual(failure.kind, .authenticationRefused)
        XCTAssertEqual(failure.detail, .readable("alice@workstation.example: Permission denied (publickey)."))
        XCTAssertEqual(failure.connectFailure(jumpIndex: 0),
                       ConnectFailure(hop: .jump(index: 0), stage: .session, cause: .authRejected))
    }

    func testHostKeyAndUnknownHostAreDistinct() throws {
        XCTAssertEqual(classify("@@@@@@@@@@\nHost key verification failed.\n").kind, .hostKey)
        XCTAssertEqual(classify("Host key for workstation.example has changed and you have requested strict "
            + "checking.\nHost key verification failed.").kind, .hostKey)
        XCTAssertEqual(classify("ssh: Could not resolve hostname workstation.example").kind, .unresolved)
    }

    func testMissingSshRefusedAndUnreachable() throws {
        let missing = classify("sh: line 1: ssh: command not found", exitCode: 127)
        XCTAssertEqual(missing.kind, .sshMissing)
        XCTAssertEqual(missing.connectFailure(jumpIndex: 1).code, "jump_ssh_missing")
        XCTAssertEqual(classify("", exitCode: 127).kind, .sshMissing)
        XCTAssertEqual(classify("ssh: connect to host workstation.example port 22: Connection refused").kind,
                       .connectionRefused)
        XCTAssertEqual(classify("ssh: connect to host workstation.example port 22: Connection timed out").kind,
                       .unreachable)
        XCTAssertEqual(classify("ssh: connect to host workstation.example port 22: No route to host").kind,
                       .unreachable)
    }

    func testUnknownOutputIsSanitizedAndBounded() throws {
        let failure = classify("\u{1b}[31mssh: something odd happened\u{1b}[0m\n" + String(repeating: "x", count: 400))
        XCTAssertEqual(failure.kind, .unknown)
        XCTAssertEqual(failure.detail, .readable("ssh: something odd happened"))
        guard case .readable(let long)? = classify(String(repeating: "y", count: 400)).detail else {
            return XCTFail("expected readable detail")
        }
        XCTAssertLessThanOrEqual(long.unicodeScalars.count, 200)
        XCTAssertNil(classify("").detail)
        XCTAssertEqual(classify("debug1: noise\n").detail, nil)
    }
}
