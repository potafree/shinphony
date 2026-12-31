#!/usr/bin/env bash
# Tier A macOS SwiftUI ImageRenderer catalog for all non-UIKit extensions:
# TaskActivityView (Lock Screen), TaskActivityWidget (Dynamic Island),
# TaskActivityWatchView (.small), HostPulseContent (5 families), and
# NotificationService mock banners driven by the real NotificationService.project().
# Zero simulator boot. SwiftUI harness lives under native-ios/Extensions/TaskActivity/PreviewCatalog/
# to keep native-ios/ 100% SwiftUI-free (NR10).
set -euo pipefail

OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="${2:-}"; shift 2 ;;
    --out=*) OUT="${1#--out=}"; shift ;;
    -h|--help)
      echo "usage: $0 --out <dir>"
      exit 0
      ;;
    *)
      echo "render_extensions_catalog: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$OUT" ]; then
  echo "usage: $0 --out <dir>" >&2
  exit 2
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"
mkdir -p "$TMPDIR" "$OUT"
BUILD="$(mktemp -d "$TMPDIR/shin-ext-catalog.XXXXXX")"
trap 'rm -rf "${BUILD:-}"' EXIT

CHC_DIR="$REPO_ROOT/native-ios/Packages/ShinHcFormat/Sources/CHcMessage"
FORMAT_SWIFT="$REPO_ROOT/native-ios/Extensions/Format/HcSurfaceFormatter.swift"
SHIM_DIR="$BUILD/shims"
MOD_DIR="$BUILD/mods"
mkdir -p "$SHIM_DIR/chc" "$MOD_DIR"

# 1. Compile the real C99 HC parser and emit its Clang module map + HcSurfaceFormat Swift module.
cat > "$SHIM_DIR/chc/module.modulemap" <<EOF
module CHcMessage {
    header "$CHC_DIR/include/chc_message.h"
    export *
}
EOF

clang -std=c99 -O2 -I"$CHC_DIR/include" -c "$CHC_DIR/chc_message.c" -o "$BUILD/chc_message.o"

xcrun swiftc -parse-as-library -emit-library -emit-module \
  -module-name HcSurfaceFormat \
  -emit-module-path "$MOD_DIR/HcSurfaceFormat.swiftmodule" \
  -Xcc -fmodule-map-file="$SHIM_DIR/chc/module.modulemap" \
  -Xcc -I"$CHC_DIR/include" \
  "$FORMAT_SWIFT" \
  "$BUILD/chc_message.o" \
  -o "$BUILD/libHcSurfaceFormat.dylib"

# 2. Emit minimal macOS ActivityKit and WidgetKit shims so shipping extension sources compile unchanged.
cat > "$SHIM_DIR/ActivityKit.swift" <<'EOF'
import Foundation

public protocol ActivityAttributes: Decodable, Encodable {
  associatedtype ContentState: Decodable, Encodable, Hashable
}

public struct ActivityViewContext<Attributes: ActivityAttributes> {
  public let attributes: Attributes
  public let state: Attributes.ContentState
  public let isStale: Bool

  public init(attributes: Attributes, state: Attributes.ContentState, isStale: Bool = false) {
    self.attributes = attributes
    self.state = state
    self.isStale = isStale
  }
}
EOF

xcrun swiftc -parse-as-library -emit-library -emit-module \
  -module-name ActivityKit \
  -emit-module-path "$MOD_DIR/ActivityKit.swiftmodule" \
  "$SHIM_DIR/ActivityKit.swift" \
  -o "$BUILD/libActivityKit.dylib"

cat > "$SHIM_DIR/WidgetKit.swift" <<'EOF'
import ActivityKit
import Foundation
import SwiftUI

public enum ActivityFamily: Equatable, Sendable {
  case small
  case medium
}

private struct ActivityFamilyKey: EnvironmentKey {
  static let defaultValue: ActivityFamily = .medium
}

public extension EnvironmentValues {
  var activityFamily: ActivityFamily {
    get { self[ActivityFamilyKey.self] }
    set { self[ActivityFamilyKey.self] = newValue }
  }
}

public extension Widget {
  static func main() {}
}

public struct DynamicIslandExpandedRegionPosition: Equatable, Sendable {
  public static let leading = Self(raw: 0)
  public static let trailing = Self(raw: 1)
  public static let bottom = Self(raw: 2)
  public static let center = Self(raw: 3)
  let raw: Int
}

public struct DynamicIslandExpandedRegion<Content: View> {
  public let position: DynamicIslandExpandedRegionPosition
  public let content: AnyView

  public init(
    _ position: DynamicIslandExpandedRegionPosition,
    @ViewBuilder content: () -> Content
  ) {
    self.position = position
    self.content = AnyView(content())
  }
}

public struct DynamicIslandExpandedContent {
  public var leading: AnyView = AnyView(EmptyView())
  public var trailing: AnyView = AnyView(EmptyView())
  public var bottom: AnyView = AnyView(EmptyView())
  public var center: AnyView = AnyView(EmptyView())
}

@resultBuilder
public struct DynamicIslandExpandedContentBuilder {
  public static func buildBlock<A: View, B: View, C: View>(
    _ r1: DynamicIslandExpandedRegion<A>,
    _ r2: DynamicIslandExpandedRegion<B>,
    _ r3: DynamicIslandExpandedRegion<C>
  ) -> DynamicIslandExpandedContent {
    var out = DynamicIslandExpandedContent()
    for (pos, view) in [(r1.position, r1.content), (r2.position, r2.content), (r3.position, r3.content)] {
      if pos == .leading { out.leading = view }
      else if pos == .trailing { out.trailing = view }
      else if pos == .bottom { out.bottom = view }
      else if pos == .center { out.center = view }
    }
    return out
  }
}

public struct DynamicIsland {
  public let expandedLeading: AnyView
  public let expandedTrailing: AnyView
  public let expandedBottom: AnyView
  public let compactLeading: AnyView
  public let compactTrailing: AnyView
  public let minimal: AnyView
  public var keylineTintColor: Color?
  public var url: URL?

  public init<CompactLeading: View, CompactTrailing: View, Minimal: View>(
    @DynamicIslandExpandedContentBuilder expanded: () -> DynamicIslandExpandedContent,
    @ViewBuilder compactLeading: () -> CompactLeading,
    @ViewBuilder compactTrailing: () -> CompactTrailing,
    @ViewBuilder minimal: () -> Minimal
  ) {
    let e = expanded()
    self.expandedLeading = e.leading
    self.expandedTrailing = e.trailing
    self.expandedBottom = e.bottom
    self.compactLeading = AnyView(compactLeading())
    self.compactTrailing = AnyView(compactTrailing())
    self.minimal = AnyView(minimal())
  }

  public func keylineTint(_ color: Color?) -> DynamicIsland {
    var copy = self
    copy.keylineTintColor = color
    return copy
  }

  public func widgetURL(_ url: URL?) -> DynamicIsland {
    var copy = self
    copy.url = url
    return copy
  }
}

public struct ActivityConfiguration<Attributes: ActivityAttributes>: WidgetConfiguration {
  public typealias Body = Never
  public let makeContent: (ActivityViewContext<Attributes>) -> AnyView
  public let makeIsland: (ActivityViewContext<Attributes>) -> DynamicIsland

  public var body: Never { fatalError("host shim") }

  public init<Content: View>(
    for attributesType: Attributes.Type = Attributes.self,
    @ViewBuilder content: @escaping (ActivityViewContext<Attributes>) -> Content,
    dynamicIsland: @escaping (ActivityViewContext<Attributes>) -> DynamicIsland
  ) {
    self.makeContent = { AnyView(content($0)) }
    self.makeIsland = dynamicIsland
  }

  public func supplementalActivityFamilies(_ families: [ActivityFamily]) -> ActivityConfiguration<Attributes> {
    self
  }
}

public extension View {
  func widgetURL(_ url: URL?) -> some View { self }
  func widgetAccentable(_ accentable: Bool = true) -> some View { self }
  func activityBackgroundTint(_ color: Color?) -> some View { self }
  func activitySystemActionForegroundColor(_ color: Color?) -> some View { self }
}
EOF

xcrun swiftc -parse-as-library -emit-library -emit-module \
  -module-name WidgetKit \
  -emit-module-path "$MOD_DIR/WidgetKit.swiftmodule" \
  -I"$MOD_DIR" \
  -L"$BUILD" -lActivityKit \
  "$SHIM_DIR/WidgetKit.swift" \
  -o "$BUILD/libWidgetKit.dylib"

# 3. Copy TaskActivityWidget.swift to temp build dir strictly to strip @main
# (so our harness @main can invoke TaskActivityWidget.makeConfiguration() directly).
sed 's/^@main$/\/\/ @main/' "$REPO_ROOT/native-ios/Extensions/TaskActivity/TaskActivityWidget.swift" > "$BUILD/TaskActivityWidget.host.swift"

# 4. Compile shipping sources + harness into a single macOS executable.
xcrun swiftc -O -swift-version 5 \
  -I"$MOD_DIR" \
  -Xcc -fmodule-map-file="$SHIM_DIR/chc/module.modulemap" \
  -Xcc -I"$CHC_DIR/include" \
  -L"$BUILD" \
  -Xlinker -rpath -Xlinker "$BUILD" \
  -lHcSurfaceFormat -lActivityKit -lWidgetKit \
  "$BUILD/chc_message.o" \
  "$REPO_ROOT/native-ios/Packages/ShinShared/Sources/ShinShared/Shared/PrivateNotificationShared.swift" \
  "$REPO_ROOT/native-ios/Packages/ShinShared/Sources/ShinShared/Shared/WidgetPulseSnapshot.swift" \
  "$REPO_ROOT/native-ios/Extensions/TaskActivity/TaskActivityAttributes.swift" \
  "$REPO_ROOT/native-ios/Extensions/TaskActivity/TaskActivityView.swift" \
  "$BUILD/TaskActivityWidget.host.swift" \
  "$REPO_ROOT/native-ios/Extensions/TaskActivity/HostPulseWidget.swift" \
  "$REPO_ROOT/native-ios/Extensions/NotificationService/NotificationService.swift" \
  "$REPO_ROOT/native-ios/Extensions/TaskActivity/PreviewCatalog/render_extensions_catalog.swift" \
  -o "$BUILD/render_extensions_catalog"

"$BUILD/render_extensions_catalog" "$OUT"
