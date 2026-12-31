#!/usr/bin/env bash
set -euo pipefail

NATIVE_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export NATIVE_ROOT
export TMPDIR="${TMPDIR:-/tmp}"
[ -d "$TMPDIR" ] || { TMPDIR="$(mktemp -d)"; export TMPDIR; }

exec nice -n 10 python3 - "$@" <<'PY'
"""Package dependency allowlist (architecture.md section 1, plan section 2.2).

usage: 10-package-graph.sh                 self-test, then check native-ios/Packages against tool/package_graph.json
       10-package-graph.sh --self-test     fixture tests only
       10-package-graph.sh --packages DIR --graph FILE [--repo DIR]
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile

DUMP_TIMEOUT_S = 120


def dump_package(package_dir):
    result = subprocess.run(
        ["swift", "package", "dump-package"],
        cwd=package_dir, capture_output=True, text=True, timeout=DUMP_TIMEOUT_S,
    )
    if result.returncode != 0:
        raise RuntimeError(f"{package_dir}: swift package dump-package failed: {result.stderr.strip()[-400:]}")
    return json.loads(result.stdout)


def load_manifests(packages_dir):
    manifests = {}
    for name in sorted(os.listdir(packages_dir)):
        package_dir = os.path.join(packages_dir, name)
        if os.path.isfile(os.path.join(package_dir, "Package.swift")):
            manifests[name] = dump_package(package_dir)
    return manifests


def declared_dependencies(manifest, packages_dir, repo_dir, external):
    names = []
    for dependency in manifest.get("dependencies", []):
        for kind, entries in dependency.items():
            for entry in entries:
                if kind != "fileSystem":
                    names.append(f"{entry.get('identity', '?')} (remote)")
                    continue
                path = os.path.realpath(entry["path"])
                if os.path.dirname(path) == os.path.realpath(packages_dir):
                    names.append(os.path.basename(path))
                    continue
                relative = os.path.relpath(path, os.path.realpath(repo_dir))
                names.append(next((name for name, where in external.items() if where == relative), relative))
    return names


def target_edges(manifests):
    by_identity = {name.lower(): name for name in manifests}
    products = {
        (name, product["name"]): product["targets"]
        for name, manifest in manifests.items() for product in manifest.get("products", [])
    }
    kinds, edges = {}, {}
    for name, manifest in manifests.items():
        local = {target["name"] for target in manifest["targets"]}
        for target in manifest["targets"]:
            node = (name, target["name"])
            kinds[node] = target["type"]
            edges[node] = []
            for dependency in target.get("dependencies", []):
                for form, value in dependency.items():
                    if form in ("byName", "target") and value[0] in local:
                        edges[node].append((name, value[0]))
                        continue
                    if form == "product":
                        owner = by_identity.get(value[1].lower())
                    else:
                        owner = next((package for (package, product) in products if product == value[0]), None)
                    for member in products.get((owner, value[0]), []):
                        edges[node].append((owner, member))
    return kinds, edges


def binary_reached(start, kinds, edges):
    seen, stack = {start}, [start]
    while stack:
        node = stack.pop()
        if kinds.get(node) == "binary":
            return node
        for following in edges.get(node, []):
            if following not in seen:
                seen.add(following)
                stack.append(following)
    return None


def violations(graph, manifests, packages_dir, repo_dir):
    found = []
    listed = graph["packages"]
    exempt = set(graph.get("binary_exempt_ui", []))
    kinds, edges = target_edges(manifests)
    for name, manifest in manifests.items():
        if name not in listed:
            found.append(f"{name}: package is not listed in the graph")
            continue
        allowed = set(listed[name]["allowed"])
        for dependency in declared_dependencies(manifest, packages_dir, repo_dir, graph.get("external", {})):
            if dependency not in allowed:
                found.append(f"{name}: dependency {dependency} is not allowed")
        if listed[name]["kind"] != "ui" or name in exempt:
            continue
        for target in manifest["targets"]:
            binary = binary_reached((name, target["name"]), kinds, edges)
            if binary:
                found.append(f"{name}: ui target {target['name']} reaches binary target {binary[0]}/{binary[1]}")
    return found


FIXTURE_GRAPH = {
    "schema": "shinphony.package-graph.v1",
    "binary_exempt_ui": ["TermView"],
    "external": {},
    "packages": {
        "Kit": {"kind": "contract", "allowed": []},
        "Blob": {"kind": "binary", "allowed": []},
        "Wire": {"kind": "logic", "allowed": ["Kit", "Blob"]},
        "ListUI": {"kind": "ui", "allowed": ["Kit", "Wire"]},
        "TermView": {"kind": "ui", "allowed": ["Blob"]},
    },
}

MANIFEST_HEAD = '// swift-tools-version: 5.9\nimport PackageDescription\nlet package = Package(name: "%s", '

FIXTURE_PACKAGES = {
    "Kit": 'products: [.library(name: "Kit", targets: ["Kit"])], targets: [.target(name: "Kit")])',
    "Blob": 'products: [.library(name: "Blob", targets: ["Blob"])], '
            'targets: [.binaryTarget(name: "Blob", path: "Blob.xcframework")])',
    "Wire": 'products: [.library(name: "Wire", targets: ["Wire"]), .library(name: "WireBlob", targets: ["WireBlob"])], '
            'dependencies: [.package(path: "../Kit"), .package(path: "../Blob")], '
            'targets: [.target(name: "Wire", dependencies: ["Kit"]), '
            '.target(name: "WireBlob", dependencies: ["Wire", "Blob"])])',
    "TermView": 'products: [.library(name: "TermView", targets: ["TermView"])], '
                'dependencies: [.package(path: "../Blob")], '
                'targets: [.target(name: "TermView", dependencies: ["Blob"])])',
}

LIST_UI = {
    "pure product of a package that also has a binary-linked target":
        ('dependencies: [.package(path: "../Kit"), .package(path: "../Wire")], '
         'targets: [.target(name: "ListUI", dependencies: ["Kit", .product(name: "Wire", package: "Wire")]), '
         '.testTarget(name: "ListUIUIKitTests", dependencies: ["ListUI"])])', []),
    "dependency that the graph does not allow":
        ('dependencies: [.package(path: "../Kit"), .package(path: "../Blob")], '
         'targets: [.target(name: "ListUI", dependencies: ["Kit"])])', ["ListUI: dependency Blob is not allowed"]),
    "ui target that reaches a binary target through a product":
        ('dependencies: [.package(path: "../Wire")], '
         'targets: [.target(name: "ListUI", dependencies: [.product(name: "WireBlob", package: "Wire")])])',
         ["ListUI: ui target ListUI reaches binary target Blob/Blob"]),
    "ui test target that reaches a binary target":
        ('dependencies: [.package(path: "../Kit"), .package(path: "../Wire")], '
         'targets: [.target(name: "ListUI", dependencies: ["Kit"]), '
         '.testTarget(name: "ListUITests", dependencies: ["ListUI", .product(name: "WireBlob", package: "Wire")])])',
         ["ListUI: ui target ListUITests reaches binary target Blob/Blob"]),
    "remote dependency":
        ('dependencies: [.package(url: "https://example.com/acme/Kit.git", from: "1.0.0")], '
         'targets: [.target(name: "ListUI")])', ["ListUI: dependency kit (remote) is not allowed"]),
}


def write_fixture(root, name, body):
    package_dir = os.path.join(root, name)
    os.makedirs(package_dir, exist_ok=True)
    with open(os.path.join(package_dir, "Package.swift"), "w") as handle:
        handle.write(MANIFEST_HEAD % name + body + "\n")


def self_test():
    failed = 0
    with tempfile.TemporaryDirectory(prefix="package-graph-selftest-") as root:
        for name, body in FIXTURE_PACKAGES.items():
            write_fixture(root, name, body)
        for title, (body, expected) in LIST_UI.items():
            write_fixture(root, "ListUI", body)
            found = violations(FIXTURE_GRAPH, load_manifests(root), root, root)
            verdict = "accepted" if not expected else "rejected"
            if found == expected:
                print(f"self-test ok: {verdict}: {title}")
            else:
                failed += 1
                print(f"self-test FAIL: {title}: expected {expected}, got {found}", file=sys.stderr)
        shutil.rmtree(os.path.join(root, "ListUI"))
        write_fixture(root, "Stray", 'targets: [.target(name: "Stray")])')
        found = violations(FIXTURE_GRAPH, load_manifests(root), root, root)
        if found == ["Stray: package is not listed in the graph"]:
            print("self-test ok: rejected: package missing from the graph")
        else:
            failed += 1
            print(f"self-test FAIL: package missing from the graph: got {found}", file=sys.stderr)
    print(f"self-test: {len(LIST_UI) + 1 - failed} passed, {failed} failed")
    return failed


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--packages")
    parser.add_argument("--graph")
    parser.add_argument("--repo")
    args = parser.parse_args()
    native_root = os.environ["NATIVE_ROOT"]
    custom = bool(args.packages or args.graph)
    if not custom and self_test():
        return 1
    if args.self_test:
        return 0
    packages_dir = args.packages or os.path.join(native_root, "Packages")
    graph_path = args.graph or os.path.join(native_root, "tool", "package_graph.json")
    repo_dir = args.repo or os.path.dirname(native_root)
    with open(graph_path) as handle:
        graph = json.load(handle)
    manifests = load_manifests(packages_dir)
    found = violations(graph, manifests, packages_dir, repo_dir)
    for line in found:
        print(f"FAIL: {line}", file=sys.stderr)
    print(f"package graph: {len(manifests)} packages checked, {len(found)} violation(s)")
    return 1 if found else 0


sys.exit(main())
PY
