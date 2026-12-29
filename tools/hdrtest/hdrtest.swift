// tools/hdrtest: plays a film with Apple's player in a window of its own, looks at that window and prints the colours of its four quarters. For backlog item 42
// (HDR films were black). usage: hdrtest FILM [SECONDS]. Needs no permission: a program may look at its own windows.
import AppKit
import AVFoundation

typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
let capture = unsafeBitCast(dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage"), to: Capture?.self)

let args = CommandLine.arguments
guard args.count > 1, let capture else { print("usage: hdrtest FILM [SECONDS]"); exit(2) }
let seconds = args.count > 2 ? Double(args[2]) ?? 4 : 4
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 640, height: 360), styleMask: [.borderless], backing: .buffered, defer: false)
let view = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
let player = AVPlayer(url: URL(fileURLWithPath: args[1]))
let layer = AVPlayerLayer(player: player)
view.wantsLayer = true
view.layer!.backgroundColor = NSColor.magenta.cgColor              // seen where the film draws nothing at all
layer.frame = view.bounds
view.layer!.addSublayer(layer)
window.contentView = view
window.level = .floating
window.orderFrontRegardless()
player.isMuted = true
player.play()

DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
    guard let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() else { print("no picture of the window"); exit(1) }
    var bytes = [UInt8](repeating: 0, count: 64 * 36 * 4)
    let context = CGContext(data: &bytes, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 36))
    func at(_ x: Int, _ y: Int) -> String { let i = (y * 64 + x) * 4; return "\(bytes[i]),\(bytes[i + 1]),\(bytes[i + 2])" }
    print("at \(String(format: "%.1f", player.currentTime().seconds)) s, \(image.width)x\(image.height), ready \(layer.isReadyForDisplay), error \(player.currentItem?.error.map { "\($0)" } ?? "none")")
    print("red \(at(16, 9))  green \(at(48, 9))  blue \(at(16, 27))  grey \(at(48, 27))")
    exit(0)
}
app.run()
