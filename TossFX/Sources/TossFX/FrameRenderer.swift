import AppKit
import Metal
import SpriteKit
import UniformTypeIdentifiers

/// Development aid: `TossFX --render <theme> <file.png>` plays a toss offscreen and
/// writes a contact sheet on a half light, half dark backdrop.
@MainActor
enum FrameRenderer {
    static func run(theme: Theme, output: String, frames: Int = 30, columns: Int = 6, interval: Double = 0.12) {
        let size = CGSize(width: 640, height: 480)
        let device = MTLCreateSystemDefaultDevice()!
        let renderer = SKRenderer(device: device)
        let queue = device.makeCommandQueue()!
        var cues: [String] = []
        var now = 0.0, finishedAt: Double?
        let scene = TossScene(size: size, usable: CGRect(origin: .zero, size: size), theme: theme) {
            cues.append(String(format: "%.2fs %@", now, $0.rawValue))
        }
        scene.onFinished = { finishedAt = now }
        renderer.scene = scene
        scene.toss([UTType.png, .folder].map { Overlay.texture(for: NSWorkspace.shared.icon(for: $0)) },
                   from: CGPoint(x: 130, y: 230))

        // SKRenderer draws at the main display's scale.
        let pixels = NSScreen.main?.backingScaleFactor ?? 2
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width * pixels), height: Int(size.height * pixels), mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        let target = device.makeTexture(descriptor: desc)!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        let rows = (frames + columns - 1) / columns
        let cell = CGSize(width: size.width / 2, height: size.height / 2)
        let sheet = CGRect(x: 0, y: 0, width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows))
        let image = drawnImage(sheet, scale: 1) { ctx in
            let step = 1.0 / 60
            var tick = 0
            let began = CACurrentMediaTime()
            for frame in 0..<frames {
                let until = Double(frame) * interval
                while now <= until {
                    // Particles and shader time follow the real clock, so play at real speed.
                    Thread.sleep(forTimeInterval: max(0, began + now - CACurrentMediaTime()))
                    renderer.update(atTime: began + now)
                    let buffer = queue.makeCommandBuffer()!
                    renderer.render(withViewport: CGRect(origin: .zero, size: size), commandBuffer: buffer, renderPassDescriptor: pass)
                    buffer.commit()
                    buffer.waitUntilCompleted()
                    tick += 1
                    now = Double(tick) * step
                }
                let box = CGRect(x: CGFloat(frame % columns) * cell.width, y: sheet.height - CGFloat(frame / columns + 1) * cell.height,
                                 width: cell.width, height: cell.height)
                ctx.setFillColor(rgb(0xF2F2F4))
                ctx.fill(box)
                ctx.setFillColor(rgb(0x1E2530))
                ctx.fill(box.divided(atDistance: box.width * 0.75, from: .minXEdge).remainder)
                ctx.draw(Self.image(of: target), in: box)
                ctx.setStrokeColor(rgb(0x888888))
                ctx.stroke(box)
            }
        }
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        try! png.write(to: URL(fileURLWithPath: output))
        print("cues:", cues.joined(separator: ", "))
        print("finished:", finishedAt.map { String(format: "%.2fs", $0) } ?? "not within \(now)s")
    }

    private static func image(of texture: MTLTexture) -> CGImage {
        let w = texture.width, h = texture.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
        return ctx.makeImage()!
    }
}
