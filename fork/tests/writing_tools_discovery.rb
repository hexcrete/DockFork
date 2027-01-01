#!/usr/bin/env ruby
# Exercise the real metadata, admission and cache checks without reading any live windows.
require 'tmpdir'

dir = File.expand_path('../../DockDoor/Utilities/Window Management', __dir__)
shared = File.read("#{dir}/WindowDiscoveryShared.swift")
util = File.read("#{dir}/WindowUtil.swift")
def declaration(source, name)
  source[/^#{Regexp.escape(name)}.*?^\}/m] or abort "Missing #{name}"
end

capture = util[/^    static func captureAndCacheWindowInfo\(.*?^    \}/m]
abort 'SCK fast path bypasses system overlay checks' unless capture&.match?(/guard !attributes\.isSystemOverlay else \{ return \}\s+let shouldWindowBeCaptured/)
abort 'Cache validation must reject late overlays' unless shared.include?('if isTransientUntitledDialog(axWindow) { return false }')
source = <<~'SWIFT'
import Cocoa
struct NSRunningApplication { let bundleIdentifier: String?; var executableURL: URL? }
enum Key { case disableMinWindowSizeFilter, enableLivePreview }
enum Defaults { static subscript(_ key: Key) -> Bool { key == .disableMinWindowSizeFilter } }
final class AXUIElement {
 let kind: String
 var subkind: String?, label: String?, name = "", close: AXUIElement?
 var dimensions = CGSize(width: 53, height: 48)
 var nodes: [AXUIElement] = []
 var reads = 0
 init(_ kind: String, _ label: String? = nil) { self.kind = kind; self.label = label }
 func role() throws -> String? { kind }
 func subrole() throws -> String? { subkind }
 func title() throws -> String? { name }
 func size() throws -> CGSize? { dimensions }
 func position() throws -> CGPoint? { .zero }
 func children() throws -> [AXUIElement]? { reads += 1; return nodes }
 func resolvedCloseButton() -> AXUIElement? { close }
 func closeButton() throws -> AXUIElement? { close }
 func minimizeButton() throws -> AXUIElement? { nil }
 func isMinimized() throws -> Bool? { false }
 func isFullscreen() throws -> Bool? { false }
 func attribute<T>(_ key: String, _ type: T.Type) throws -> T? {
   if key == kAXDescriptionAttribute { return label as? T }
   if key == kAXIdentifierAttribute { return nil }
   return false as? T
 }
}
SWIFT
source += shared.lines.find { |line| line.start_with?('let AXMinWindowSize:') }
%w[WindowCandidateAttributes WindowCandidateDiscriminator].each_with_index do |name, i|
  source += declaration(shared, "#{i.zero? ? 'struct' : 'enum'} #{name} {") + "\n"
end
source += declaration(shared, 'func isTransientUntitledDialog(') + "\n"
source += <<~'SWIFT'
let window = AXUIElement(kAXWindowRole), button = AXUIElement(kAXButtonRole, "affordance")
let image = AXUIElement(kAXImageRole, "Writing Tools")
window.subkind = kAXDialogSubrole
func check(_ overlay: Bool, file: StaticString = #file, line: UInt = #line) {
 let attributes = WindowCandidateAttributes(axWindow: window)
 precondition(attributes.isSystemOverlay == overlay, file: file, line: line)
 for host in ["com.apple.Notes", "com.apple.Safari", "org.example.Editor"] {
   let app = NSRunningApplication(bundleIdentifier: host)
   precondition(WindowCandidateDiscriminator.isPotentialAXWindow(app: app, level: nil, attributes: attributes) != overlay, file: file, line: line)
   precondition(WindowCandidateDiscriminator.isActualWindow(app: app, windowID: 1, level: 0, attributes: attributes) != overlay, file: file, line: line)
 }
}
window.nodes = [button, image]
check(true)
precondition(window.reads == 1 && isTransientUntitledDialog(window))
window.nodes.reverse()
check(true)
window.dimensions = CGSize(width: 68, height: 58)
check(true)
image.label = "Copy progress"
check(false)
precondition(!isTransientUntitledDialog(window))
image.label = nil
check(false)
image.label = "Writing Tools"
window.nodes.append(AXUIElement(kAXStaticTextRole))
check(false)
window.nodes = [button, AXUIElement(kAXButtonRole, "Writing Tools")]
check(false)
window.nodes = [button, image]
window.dimensions.width = 320
check(false)
window.dimensions.width = 53
window.reads = 0
window.name = "Document"
check(false)
window.name = ""
window.close = button
check(false)
window.close = nil
window.subkind = kAXStandardWindowSubrole
check(false)
precondition(window.reads == 0)
window.subkind = kAXDialogSubrole
window.nodes = []
precondition(isTransientUntitledDialog(window))
let remote = AXUIElement(kAXGroupRole)
remote.subkind = "AXHostingView"
window.nodes = [remote]
check(true)
print("PASS Writing Tools: 3 simulated hosts, small windows enabled, AX and SCK routing, cached overlays, real dialogs and remote-hosted controls")
SWIFT

Dir.mktmpdir('dockfork-writing-tools-') do |dir|
  File.write("#{dir}/checks.swift", source)
  abort 'Writing Tools checks failed' unless system('swift', "#{dir}/checks.swift")
end
