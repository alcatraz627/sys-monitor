import AppKit
import simd

/// Draws the 3D Mac on its own, from made-up readings, into picture files.
@MainActor
enum MacProbe {
    static func run(into dir: String) -> Int32 {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let r = MacRenderer() else { print("no Metal"); return 1 }
        let hot = PanelFixture.sensors(hot: true), calm = PanelFixture.sensors(hot: false), size = (w: 688, h: 572)
        func shot(_ name: String, _ reading: SensorReading, dark: Bool = true, _ camera: MacCamera, _ change: (inout MacMoment) -> Void = { _ in }) {
            let model = MacModel(reading, isDark: dark)
            var m = MacMoment(camera: camera == .rest ? camera.fitted(MacModel.corners(isLaptop: model.isLaptop, lid: MacMoment().lid), aspect: Float(size.w) / Float(size.h)) : camera, seconds: 2, turns: [0.4, 0.9], pulse: 0.3, isDark: dark)
            change(&m)
            guard let i = r.picture(model.shapes, m, width: size.w, height: size.h),
                  let c = CGContext(data: nil, width: size.w, height: size.h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return print("\(name): no picture") }
            c.setFillColor(dark ? CGColor(srgbRed: 0.13, green: 0.12, blue: 0.13, alpha: 1) : CGColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: size.w, height: size.h))
            c.draw(i, in: CGRect(x: 0, y: 0, width: size.w, height: size.h))
            try? NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            print(name, model.shapes.count, "shapes,", model.things.count, "things")
        }
        shot("rest-dark", hot, .rest)
        shot("rest-light", hot, dark: false, .rest)
        shot("calm-dark", calm, .rest)
        shot("desktop-dark", PanelFixture.desktopSensors, .rest)
        let near = MacCamera(yaw: 0.2, pitch: 0.9, distance: 210, target: [0, 6, -60])
        shot("chip-dark", hot, near) { $0.shell = 0.05 }
        shot("chip-light", hot, dark: false, near) { $0.shell = 0.05 }
        shot("left-dark", hot, MacCamera(yaw: -1.0, pitch: 0.5, distance: 330, target: [-110, 6, -60])) { $0.shell = 0.2 }
        shot("back-dark", hot, MacCamera(yaw: 2.6, pitch: 0.55, distance: 860, target: [0, 40, -20]))
        return 0
    }
}
