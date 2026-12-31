#if canImport(UIKit)
import Foundation
import GitUI
import HostRender
import ShinDesign
import ShinGit
import UIKit
import XCTest
@testable import GitUI

private final class AtlasRichGitService: GitServicing, GitRemoteServicing, @unchecked Sendable {
    var clean: Bool

    init(clean: Bool = false) { self.clean = clean }

    func currentBranch(root: String) async throws -> String { "feat/ui-atlas-rich-fixtures" }
    func fetch(root: String) async throws -> String { "Fetched origin" }
    func pull(root: String) async throws -> String { "Already up to date." }
    func push(root: String) async throws -> String { "Everything up-to-date" }

    func status(root: String) async throws -> [GitFileChange] {
        guard !clean else { return [] }
        return [
            GitFileChange(path: "src/Card.tsx", index: " ", worktree: "M", diff: Self.multiHunkDiff),
            GitFileChange(path: "src/NewPreviewCard.swift", index: "A", worktree: " "),
            GitFileChange(path: "src/LegacyEdgeSwipe.swift", index: " ", worktree: "D"),
            GitFileChange(path: "src/QuickSwitcherCard.swift", index: "R", worktree: " "),
            GitFileChange(path: "docs/notes-draft.md", index: "?", worktree: "?"),
            GitFileChange(path: "config/release.xcconfig", index: "U", worktree: "U"),
        ]
    }

    func diff(root: String, path: String) async throws -> String { Self.multiHunkDiff }

    func history(root: String, page: Int, pageSize: Int) async throws -> [GitCommit] {
        guard page == 0 else { return [] }
        return [
            GitCommit(hash: "4b260569a1b2c3d4e5f60718293a4b5c6d7e8f90", author: "me Bot", date: "2026-12-25",
                      subject: "Harden UI Atlas coverage gate & rich Tier A fixtures",
                      decorations: "HEAD -> feat/ui-atlas-rich-fixtures", graph: "* "),
            GitCommit(hash: "91d2e3f4a5b6c7d8e9f0123456789abcdef01234", author: "Alex Chen", date: "2026-12-24",
                      subject: "Retire right-edge swipe in favor of KeyBar S1+ card",
                      decorations: "origin/main", graph: "* "),
            GitCommit(hash: "3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d", author: "Alex Chen", date: "2026-12-23",
                      subject: "Add Mermaid fullscreen zoom viewer and GFM table support", graph: "* "),
        ]
    }

    func showCommit(root: String, hash: String) async throws -> String {
        """
        commit \(hash)
        Author: me Bot <bot@shinphony.example>
        Date:   2026-12-25

            Harden UI Atlas coverage gate & rich Tier A fixtures

         src/Card.tsx | 14 ++++++++------
         1 file changed, 8 insertions(+), 6 deletions(-)

        \(Self.multiHunkDiff)
        """
    }

    func stage(root: String, path: String) async throws {}
    func unstage(root: String, path: String) async throws {}

    static let multiHunkDiff = """
    diff --git a/src/Card.tsx b/src/Card.tsx
    index 8f31a12..c942b88 100644
    --- a/src/Card.tsx
    +++ b/src/Card.tsx
    @@ -1,8 +1,10 @@
     import React from "react";
    +import { StatusBadge } from "./StatusBadge";

    -export function Card({ title, body }: { title: string; body: string }) {
    +export function Card({ title, body, status }: { title: string; body: string; status: string }) {
       return (
    -    <article className="card card--notes">
    +    <article className="card card--notes card--elevated">
           <header className="card__header">
             <h3>{title}</h3>
    +        <StatusBadge value={status} />
           </header>
    @@ -14,5 +16,7 @@ export function Card({ title, body }: { title: string; body: string }) {
           <footer className="card__meta">
    -        <span>Updated recently</span>
    +        <span>Verified via Tier A HostRender</span>
    +        <span>Dark &amp; Light · Default &amp; AX3</span>
           </footer>
         </article>
       );
    """
}

@MainActor
final class GitRichAtlasRenderTests: XCTestCase {
    func testGitRichFixturesCompactDarkLightDefaultAX3() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraLarge),
        ]

        func emit(_ name: String, _ vc: UIViewController, _ size: CGSize, _ hostTheme: HostRender.Theme, _ category: UIContentSizeCategory) throws {
            let data = try HostRender.png(of: vc, size: size, theme: hostTheme, contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 3000, name)
            if let dir = HostRender.outputDirectory {
                try HostRender.write(data, name: name, to: dir)
            }
        }

        for (tName, theme, hostTheme) in themes {
            for (cName, category) in categories {
                let suffix = "\(tName)-\(cName)"

                // 1. Compact iPhone multi-status changes list (M, A, D, R, ??, UU)
                let diffService = AtlasRichGitService(clean: false)
                let diffModel = GitWorkspaceModel(service: diffService, root: "/home/me/fieldnotes", remote: diffService)
                await diffModel.loadWorkspace()
                if let first = diffModel.changes.first {
                    await diffModel.selectChange(first, presentDetail: false)
                }
                let diffVC = GitWorkspaceViewController(model: diffModel, theme: theme)
                try emit("atlas-git-diff-rich-iphone-\(suffix)", diffVC, HostRender.Device.iPhone.size, hostTheme, category)

                // 2. Regular iPad two-column multi-hunk unified diff
                try emit("atlas-git-diff-rich-ipad-\(suffix)", diffVC, CGSize(width: 1024, height: 768), hostTheme, category)

                // 3. History tab with commit list & commit detail
                let histService = AtlasRichGitService(clean: false)
                let histModel = GitWorkspaceModel(service: histService, root: "/home/me/fieldnotes", remote: histService)
                await histModel.loadWorkspace()
                histModel.setMode(.history)
                if let firstCommit = histModel.history.first {
                    await histModel.selectCommit(firstCommit, presentDetail: false)
                }
                let histVC = GitWorkspaceViewController(model: histModel, theme: theme)
                try emit("atlas-git-history-iphone-\(suffix)", histVC, HostRender.Device.iPhone.size, hostTheme, category)

                // 4. Clean working tree
                let cleanService = AtlasRichGitService(clean: true)
                let cleanModel = GitWorkspaceModel(service: cleanService, root: "/home/me/fieldnotes", remote: cleanService)
                await cleanModel.loadWorkspace()
                let cleanVC = GitWorkspaceViewController(model: cleanModel, theme: theme)
                try emit("atlas-git-clean-iphone-\(suffix)", cleanVC, HostRender.Device.iPhone.size, hostTheme, category)
            }
        }
    }
}
#endif
