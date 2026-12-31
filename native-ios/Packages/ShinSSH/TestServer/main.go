// Command shinssh-testsshd is a throwaway SSH server for ShinSSH's tests.
//
// It listens on 127.0.0.1 only, on a port the kernel picks, with a fresh
// ed25519 host key per run, and accepts exactly one example user (password
// and/or the public keys of one authorized_keys file given on the command
// line). Sessions run /bin/sh with a real PTY (pty-req, window-change) or
// with separate stdout/stderr pipes (exec without a PTY), and report
// exit-status. It also forwards `direct-tcpip` channels to 127.0.0.1 only
// (SP-06 jump tests) and `direct-streamlocal@openssh.com` channels to Unix
// sockets (SP-06 streamlocal tests).
//
// On start it prints one line to stdout:
//
//	READY port=<n> hostkey=SHA256:<base64> [extra=<type>=SHA256:<base64>,...]
//
// `hostkey` is the ed25519 key; -extra-hostkeys adds more host keys (ecdsa)
// so a test can see which one the client negotiates (#728).
//
// and then serves until stdin is closed or the process is killed. Events
// (auth results, global requests, window changes) are appended to -events.
// Test fixture only: it is never shipped and never listens beyond loopback.
package main

import (
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/rand"
	"encoding/binary"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"os/exec"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/creack/pty"
	"golang.org/x/crypto/ssh"
)

var (
	flagUser     = flag.String("user", "example", "the only accepted user name")
	flagPassword = flag.String("password", "", "accepted password (empty: password auth off)")
	flagAuthKey  = flag.String("authorized-key", "", "path of an authorized_keys file (OpenSSH format, one or more keys)")
	flagEvents   = flag.String("events", "", "file to append events to")
	flagHome     = flag.String("home", "", "HOME and working directory for sessions")
	flagAlgos    = flag.String("pubkey-algos", "", "comma-separated public key auth algorithms (empty: x/crypto defaults)")
	flagNone     = flag.Bool("none", false, "accept the none method")
	flagKbd      = flag.String("kbd", "", "keyboard-interactive rounds: rounds split by ';', prompts by '|', each 'question=answer'")
	flagSftp     = flag.String("sftp-server", defaultSftpServer(), "path of an OpenSSH sftp-server binary for the sftp subsystem (empty: subsystem refused)")
	flagSftpDeny = flag.String("sftp-deny", "", "sftp-server -P list of denied requests, e.g. posix-rename")
	flagTCPDelay = flag.Int("tcpip-delay-ms", 0, "delay before answering each direct-tcpip open (late-open tests)")
	flagExtraKey = flag.String("extra-hostkeys", "", "comma-separated extra host key types besides ed25519: ecdsa")
	flagTCPClose = flag.Int("tcpip-close-port", 0, "direct-tcpip to this port: accept, send \"bye\", then CLOSE without EOF")
)

var eventsMu sync.Mutex

func defaultSftpServer() string {
	for _, p := range []string{"/usr/libexec/sftp-server", "/usr/lib/openssh/sftp-server"} {
		if st, err := os.Stat(p); err == nil && st.Mode().IsRegular() {
			return p
		}
	}
	return ""
}

func event(format string, args ...any) {
	if *flagEvents == "" {
		return
	}
	eventsMu.Lock()
	defer eventsMu.Unlock()
	f, err := os.OpenFile(*flagEvents, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return
	}
	fmt.Fprintf(f, format+"\n", args...)
	f.Close()
}

func main() {
	flag.Parse()
	log.SetFlags(0)
	log.SetPrefix("testsshd: ")

	_, hostPriv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		log.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(hostPriv)
	if err != nil {
		log.Fatal(err)
	}

	if *flagAuthKey != "" && len(readAuthorized()) == 0 {
		log.Fatal("no key in ", *flagAuthKey)
	}

	cfg := &ssh.ServerConfig{
		PasswordCallback: func(c ssh.ConnMetadata, pw []byte) (*ssh.Permissions, error) {
			ok := *flagPassword != "" && c.User() == *flagUser && string(pw) == *flagPassword
			event("auth password user=%s ok=%v", c.User(), ok)
			if ok {
				return nil, nil
			}
			return nil, fmt.Errorf("denied")
		},
		PublicKeyCallback: func(c ssh.ConnMetadata, k ssh.PublicKey) (*ssh.Permissions, error) {
			ok := false
			for _, a := range readAuthorized() {
				if c.User() == *flagUser && string(k.Marshal()) == string(a.Marshal()) {
					ok = true
				}
			}
			event("auth publickey user=%s type=%s ok=%v", c.User(), k.Type(), ok)
			if ok {
				// Carried to AuthLogCallback, which runs only after the
				// signature was verified (x/crypto checks it after this).
				return &ssh.Permissions{Extensions: map[string]string{
					"key": k.Type() + " " + ssh.FingerprintSHA256(k),
				}}, nil
			}
			return nil, fmt.Errorf("denied")
		},
		// One line per auth request. For publickey with a signature, ok=true
		// means x/crypto verified the signature over the session id with
		// the authorized key (SP-06 P2, M22): a key query alone never logs
		// ok=true here.
		AuthLogCallback: func(c ssh.ConnMetadata, method string, err error) {
			event("authlog method=%s ok=%v", method, err == nil)
		},
	}
	cfg.AddHostKey(signer)
	var extras []string
	for _, kind := range strings.Split(*flagExtraKey, ",") {
		switch kind {
		case "":
			continue
		case "ecdsa":
			priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
			if err != nil {
				log.Fatal(err)
			}
			extra, err := ssh.NewSignerFromKey(priv)
			if err != nil {
				log.Fatal(err)
			}
			cfg.AddHostKey(extra)
			extras = append(extras, extra.PublicKey().Type()+"="+ssh.FingerprintSHA256(extra.PublicKey()))
		default:
			log.Fatal("unknown -extra-hostkeys type ", kind)
		}
	}
	if *flagAlgos != "" {
		cfg.PublicKeyAuthAlgorithms = strings.Split(*flagAlgos, ",")
	}
	if *flagNone {
		cfg.NoClientAuth = true
		cfg.NoClientAuthCallback = func(c ssh.ConnMetadata) (*ssh.Permissions, error) {
			event("auth none user=%s ok=true", c.User())
			return nil, nil
		}
	}
	if *flagKbd != "" {
		cfg.KeyboardInteractiveCallback = keyboardInteractive(*flagKbd)
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		log.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	ready := fmt.Sprintf("READY port=%d hostkey=%s", port, ssh.FingerprintSHA256(signer.PublicKey()))
	if len(extras) > 0 {
		ready += " extra=" + strings.Join(extras, ",")
	}
	fmt.Println(ready)
	os.Stdout.Sync()

	// Exit when the parent (the test) closes our stdin or dies.
	go func() {
		io.Copy(io.Discard, os.Stdin)
		os.Exit(0)
	}()

	for {
		conn, err := ln.Accept()
		if err != nil {
			log.Fatal(err)
		}
		go serveConn(conn, cfg)
	}
}

// readAuthorized re-reads -authorized-key on every call, so a test can
// revoke a key by rewriting the file.
func readAuthorized() []ssh.PublicKey {
	if *flagAuthKey == "" {
		return nil
	}
	raw, err := os.ReadFile(*flagAuthKey)
	if err != nil {
		return nil
	}
	var keys []ssh.PublicKey
	for len(raw) > 0 {
		k, _, _, rest, err := ssh.ParseAuthorizedKey(raw)
		if err != nil {
			break
		}
		keys = append(keys, k)
		raw = rest
	}
	return keys
}

// keyboardInteractive asks each round's questions in turn; a prompt echoes
// unless its question mentions a password.
func keyboardInteractive(spec string) func(ssh.ConnMetadata, ssh.KeyboardInteractiveChallenge) (*ssh.Permissions, error) {
	return func(c ssh.ConnMetadata, client ssh.KeyboardInteractiveChallenge) (*ssh.Permissions, error) {
		for i, round := range strings.Split(spec, ";") {
			var questions, answers []string
			var echos []bool
			for _, p := range strings.Split(round, "|") {
				q, a, _ := strings.Cut(p, "=")
				questions = append(questions, q)
				answers = append(answers, a)
				echos = append(echos, !strings.Contains(strings.ToLower(q), "password"))
			}
			got, err := client(fmt.Sprintf("round %d", i+1), "example instruction", questions, echos)
			if err != nil {
				return nil, err
			}
			ok := c.User() == *flagUser && len(got) == len(answers)
			for j := range answers {
				ok = ok && got[j] == answers[j]
			}
			event("auth kbd user=%s round=%d prompts=%d ok=%v", c.User(), i+1, len(questions), ok)
			if !ok {
				return nil, fmt.Errorf("denied")
			}
		}
		return nil, nil
	}
}

func serveConn(nc net.Conn, cfg *ssh.ServerConfig) {
	conn, chans, reqs, err := ssh.NewServerConn(nc, cfg)
	if err != nil {
		nc.Close()
		return
	}
	defer conn.Close()
	if conn.Permissions != nil {
		if k := conn.Permissions.Extensions["key"]; k != "" {
			event("accepted publickey %s", k)
		}
	}
	go func() {
		for r := range reqs {
			event("global %s", r.Type)
			if r.WantReply {
				r.Reply(false, nil)
			}
		}
	}()
	for nch := range chans {
		switch nch.ChannelType() {
		case "session":
			ch, creqs, err := nch.Accept()
			if err != nil {
				continue
			}
			go serveSession(ch, creqs)
		case "direct-tcpip":
			go forwardTCP(nch)
		case "direct-streamlocal@openssh.com":
			go forwardStreamLocal(nch)
		default:
			nch.Reject(ssh.UnknownChannelType, "unsupported channel type")
		}
	}
}

// forwardTCP serves a direct-tcpip channel (RFC 4254 §7.2), loopback only.
func forwardTCP(nch ssh.NewChannel) {
	var p struct {
		Host     string
		Port     uint32
		OrigHost string
		OrigPort uint32
	}
	if err := ssh.Unmarshal(nch.ExtraData(), &p); err != nil {
		nch.Reject(ssh.ConnectionFailed, "bad direct-tcpip payload")
		return
	}
	if p.Host != "127.0.0.1" && p.Host != "localhost" {
		event("direct-tcpip host=%s port=%d ok=false", p.Host, p.Port)
		nch.Reject(ssh.Prohibited, "loopback only")
		return
	}
	if *flagTCPDelay > 0 {
		time.Sleep(time.Duration(*flagTCPDelay) * time.Millisecond)
	}
	if *flagTCPClose != 0 && int(p.Port) == *flagTCPClose {
		ch, reqs, err := nch.Accept()
		if err != nil {
			return
		}
		go ssh.DiscardRequests(reqs)
		event("direct-tcpip host=%s port=%d ok=true close-without-eof", p.Host, p.Port)
		ch.Write([]byte("bye"))
		ch.Close()
		return
	}
	c, err := net.Dial("tcp", fmt.Sprintf("127.0.0.1:%d", p.Port))
	event("direct-tcpip host=%s port=%d ok=%v", p.Host, p.Port, err == nil)
	if err != nil {
		nch.Reject(ssh.ConnectionFailed, err.Error())
		return
	}
	splice(nch, c)
	event("direct-tcpip-closed port=%d", p.Port)
}

// forwardStreamLocal serves direct-streamlocal@openssh.com (OpenSSH
// PROTOCOL §2.4): string socket path, string reserved, uint32 reserved.
func forwardStreamLocal(nch ssh.NewChannel) {
	var p struct {
		Path      string
		Reserved  string
		Reserved2 uint32
	}
	if err := ssh.Unmarshal(nch.ExtraData(), &p); err != nil {
		nch.Reject(ssh.ConnectionFailed, "bad direct-streamlocal payload")
		return
	}
	c, err := net.Dial("unix", p.Path)
	event("streamlocal path=%s ok=%v", p.Path, err == nil)
	if err != nil {
		nch.Reject(ssh.ConnectionFailed, err.Error())
		return
	}
	splice(nch, c)
}

// splice accepts the channel and copies both ways, passing half-closes on.
func splice(nch ssh.NewChannel, c net.Conn) {
	ch, reqs, err := nch.Accept()
	if err != nil {
		c.Close()
		return
	}
	go ssh.DiscardRequests(reqs)
	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		io.Copy(c, ch)
		if hc, ok := c.(interface{ CloseWrite() error }); ok {
			hc.CloseWrite()
		}
		wg.Done()
	}()
	go func() {
		io.Copy(ch, c)
		ch.CloseWrite()
		wg.Done()
	}()
	wg.Wait()
	ch.Close()
	c.Close()
}

type ptyReq struct {
	term       string
	cols, rows uint32
}

func parsePtyReq(p []byte) (ptyReq, bool) {
	var r ptyReq
	if len(p) < 4 {
		return r, false
	}
	n := binary.BigEndian.Uint32(p)
	if uint32(len(p)) < 4+n+8 {
		return r, false
	}
	r.term = string(p[4 : 4+n])
	r.cols = binary.BigEndian.Uint32(p[4+n:])
	r.rows = binary.BigEndian.Uint32(p[8+n:])
	return r, true
}

func parseString(p []byte) (string, bool) {
	if len(p) < 4 {
		return "", false
	}
	n := binary.BigEndian.Uint32(p)
	if uint32(len(p)) < 4+n {
		return "", false
	}
	return string(p[4 : 4+n]), true
}

func serveSession(ch ssh.Channel, reqs <-chan *ssh.Request) {
	var (
		mu      sync.Mutex
		pr      *ptyReq
		ptyFile *os.File
		started bool
	)
	for req := range reqs {
		switch req.Type {
		case "pty-req":
			r, ok := parsePtyReq(req.Payload)
			if ok {
				mu.Lock()
				pr = &r
				mu.Unlock()
			}
			req.Reply(ok, nil)
		case "window-change":
			if len(req.Payload) >= 8 {
				cols := binary.BigEndian.Uint32(req.Payload)
				rows := binary.BigEndian.Uint32(req.Payload[4:])
				event("window-change cols=%d rows=%d", cols, rows)
				mu.Lock()
				if pr != nil {
					pr.cols, pr.rows = cols, rows
				}
				if ptyFile != nil {
					pty.Setsize(ptyFile, &pty.Winsize{Cols: uint16(cols), Rows: uint16(rows)})
				}
				mu.Unlock()
			}
			if req.WantReply {
				req.Reply(true, nil)
			}
		case "env":
			req.Reply(true, nil)
		case "subsystem":
			name, ok := parseString(req.Payload)
			if started || !ok || name != "sftp" || *flagSftp == "" {
				req.Reply(false, nil)
				continue
			}
			started = true
			event("subsystem sftp")
			req.Reply(true, nil)
			args := []string{*flagSftp, "-e", "-l", "QUIET"}
			if *flagHome != "" {
				args = append(args, "-d", *flagHome)
			}
			if *flagSftpDeny != "" {
				args = append(args, "-P", *flagSftpDeny)
			}
			go run(ch, args, nil)
		case "shell", "exec":
			if started {
				req.Reply(false, nil)
				continue
			}
			args := []string{"/bin/sh", "-i"}
			if req.Type == "exec" {
				cmdline, ok := parseString(req.Payload)
				if !ok {
					req.Reply(false, nil)
					continue
				}
				args = []string{"/bin/sh", "-c", cmdline}
			}
			started = true
			req.Reply(true, nil)
			mu.Lock()
			p := pr
			mu.Unlock()
			go func() {
				f := run(ch, args, p)
				if f != nil {
					mu.Lock()
					ptyFile = f
					mu.Unlock()
				}
			}()
		default:
			if req.WantReply {
				req.Reply(false, nil)
			}
		}
	}
}

func sessionEnv(p *ptyReq) []string {
	home := *flagHome
	if home == "" {
		home = os.TempDir()
	}
	env := []string{
		"HOME=" + home,
		"PATH=/usr/bin:/bin:/usr/sbin:/sbin",
		"LANG=C",
		"PS1=$ ",
	}
	if p != nil {
		env = append(env, "TERM="+p.term)
	}
	return env
}

// run starts the command and serves it to completion in the background.
// With a PTY it returns the master file (for window-change) right after start.
func run(ch ssh.Channel, args []string, p *ptyReq) *os.File {
	cmd := exec.Command(args[0], args[1:]...)
	cmd.Env = sessionEnv(p)
	cmd.Dir = *flagHome

	finish := func(err error) {
		code := 0
		if err != nil {
			if ee, ok := err.(*exec.ExitError); ok {
				if ws, ok := ee.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
					code = 128 + int(ws.Signal())
				} else {
					code = ee.ExitCode()
				}
			} else {
				code = 127
			}
		}
		ch.SendRequest("exit-status", false, ssh.Marshal(struct{ C uint32 }{uint32(code)}))
		ch.CloseWrite()
		ch.Close()
	}

	if p != nil {
		f, err := pty.StartWithSize(cmd, &pty.Winsize{Cols: uint16(p.cols), Rows: uint16(p.rows)})
		if err != nil {
			finish(err)
			return nil
		}
		go io.Copy(f, ch)
		go func() {
			var wg sync.WaitGroup
			wg.Add(1)
			go func() { io.Copy(ch, f); wg.Done() }()
			err := cmd.Wait()
			// The PTY master reports EIO once the child side is gone and
			// drained; wait for the copy so no output is lost.
			wg.Wait()
			finish(err)
			f.Close()
		}()
		return f
	}

	stdin, _ := cmd.StdinPipe()
	stdout, _ := cmd.StdoutPipe()
	stderr, _ := cmd.StderrPipe()
	if err := cmd.Start(); err != nil {
		finish(err)
		return nil
	}
	go func() { io.Copy(stdin, ch); stdin.Close() }()
	go func() {
		var wg sync.WaitGroup
		wg.Add(2)
		go func() { io.Copy(ch, stdout); wg.Done() }()
		go func() { io.Copy(ch.Stderr(), stderr); wg.Done() }()
		wg.Wait()
		finish(cmd.Wait())
	}()
	return nil
}
