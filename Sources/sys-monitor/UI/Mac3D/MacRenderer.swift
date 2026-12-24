import AppKit
import Metal
import simd

/// A slab with round corners: a chip, a battery cell, a key, a pane of glass.
/// Laid out exactly as the shader reads it.
struct MacSlab: Equatable {
    var at: SIMD4<Float>, size: SIMD4<Float>, color: SIMD4<Float>, more: SIMD4<Float>, tag: SIMD4<Float>
}
/// A round tube along a curve through four points: a cable, a wire, a heat pipe.
struct MacTube: Equatable {
    var a: SIMD4<Float>, b: SIMD4<Float>, c: SIMD4<Float>, d: SIMD4<Float>, color: SIMD4<Float>, tag: SIMD4<Float>
}

/// Everything there is to draw, in the order it has to be drawn.
struct MacShapes: Equatable {
    /// Solid things, the large ones with round corners and the many small ones without.
    var solid: [MacSlab] = [], small: [MacSlab] = []
    var tubes: [MacTube] = []
    /// What light passes through: drawn last, farthest first.
    var lid: [MacSlab] = [], light: [MacSlab] = [], glass: [MacSlab] = []
    /// How warm each of the fifteen places of the display is, 0 to 1, or -1 where that is not known.
    var display = [Float](repeating: -1, count: 15)
    var count: Int { solid.count + small.count + tubes.count + lid.count + light.count + glass.count }
}

/// What changes from one picture to the next without the shapes changing.
struct MacMoment: Equatable {
    var camera = MacCamera()
    /// How far the lid is open, in radians.
    var lid: Float = MacStage.usual
    var seconds: Float = 0
    var turns = SIMD2<Float>(0, 0)
    /// How far the pulses on the wires have come.
    var pulse: Float = 0
    /// What is lit: a part by its number, and one place of it or -1 for all. 0 is nothing.
    var part: Float = 0, place: Float = -1
    /// How far everything else steps back.
    var dim: Float = 0
    /// How much of the keyboard and the case shows. They give way as the eye comes close.
    var shell: Float = 1
    var isDark = true
}

/// Draws the Mac with the graphics chip, only when it is asked to.
final class MacRenderer: @unchecked Sendable {
    private struct World {
        var view: simd_float4x4, lid: simd_float4x4, eye: SIMD4<Float>, clock: SIMD4<Float>, pick: SIMD4<Float>, look: SIMD4<Float>
    }
    static let format = MTLPixelFormat.bgra8Unorm, samples = 4
    /// Where the lid turns, from the middle of the base.
    static let hinge = SIMD3<Float>(0, MacModel.base, -MacModel.depth / 2 + 3)

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let slabs: MTLRenderPipelineState, tubes: MTLRenderPipelineState
    private let writes: MTLDepthStencilState, reads: MTLDepthStencilState
    private var buffers: [String: MTLBuffer] = [:]
    // One fixed mesh per level of detail. All instances reuse the same vertices at triangle seams.
    private var meshes: [Int: MTLBuffer] = [:]
    private func mesh(_ steps: Int, tube: Bool) -> MTLBuffer? {
        let key = tube ? -steps : steps
        if let old = meshes[key] { return old }
        var indices: [UInt16] = []
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            indices += [a,b,c,a,c,d].map(UInt16.init)
        }
        if tube {
            for t in 0..<steps {
                for side in 0..<6 {
                    let a = t * 6 + side, b = t * 6 + (side + 1) % 6
                    quad(a, a + 6, b + 6, b)
                }
            }
        } else {
            let n = 4 * (steps + 1)
            for k in 0..<n {
                let a = 2 + k, b = 2 + (k + 1) % n
                indices += [0, a, b, 1, a + n, b + n].map(UInt16.init)
                quad(a + 3*n, b + 3*n, b + 2*n, a + 2*n)
            }
        }
        let buffer = indices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        meshes[key] = buffer
        return buffer
    }
    private var shapes = MacShapes()
    /// Two views share it for a moment while one takes the other's place, each on a thread of its own.
    private let turn = NSLock()
    private let pass = MTLRenderPassDescriptor()
    private var colors: MTLTexture?, depths: MTLTexture?

    /// Nil on a Mac without Metal, or when the instructions do not compile.
    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let lib = try device.makeLibrary(source: MacShader.source, options: nil)
            func pipe(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: v)
                d.fragmentFunction = lib.makeFunction(name: f)
                d.rasterSampleCount = Self.samples
                d.depthAttachmentPixelFormat = .depth32Float
                let c = d.colorAttachments[0]!
                c.pixelFormat = Self.format
                c.isBlendingEnabled = true
                (c.sourceRGBBlendFactor, c.sourceAlphaBlendFactor) = (.one, .one)
                (c.destinationRGBBlendFactor, c.destinationAlphaBlendFactor) = (.oneMinusSourceAlpha, .oneMinusSourceAlpha)
                return try device.makeRenderPipelineState(descriptor: d)
            }
            (slabs, tubes) = (try pipe("slab", "slabColor"), try pipe("tube", "tubeColor"))
        } catch {
            NSLog("sys-monitor: the 3D drawing is off, %@", "\(error)")
            return nil
        }
        func depth(_ write: Bool) -> MTLDepthStencilState? {
            let d = MTLDepthStencilDescriptor()
            (d.depthCompareFunction, d.isDepthWriteEnabled) = (.lessEqual, write)
            return device.makeDepthStencilState(descriptor: d)
        }
        guard let w = depth(true), let r = depth(false) else { return nil }
        (self.device, self.queue, writes, reads) = (device, queue, w, r)
    }

    func picture(_ s: MacShapes, _ m: MacMoment, into out: MTLTexture) -> MTLCommandBuffer? {
        turn.withLock { load(s); return draw(m, into: out) }
    }

    private func load(_ s: MacShapes) {
        guard s != shapes else { return }
        func keep<T: Equatable>(_ name: String, _ new: [T], _ old: [T]) {
            guard new != old else { return }
            buffers[name] = new.isEmpty ? nil : new.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        }
        keep("solid", s.solid, shapes.solid); keep("small", s.small, shapes.small); keep("tubes", s.tubes, shapes.tubes)
        keep("lid", s.lid, shapes.lid); keep("light", s.light, shapes.light); keep("glass", s.glass, shapes.glass)
        shapes = s
    }

    /// The matrix that stands the lid up. In its own space it lies flat behind the hinge, its display on top.
    static func lid(_ open: Float) -> simd_float4x4 {
        let a = .pi - open, c = cos(a), s = sin(a)
        return simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(hinge, 1)) * simd_float4x4(1)
    }

    private func targets(_ w: Int, _ h: Int) -> Bool {
        if colors?.width == w, colors?.height == h { return true }
        func make(_ f: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            (d.textureType, d.sampleCount, d.usage) = (.type2DMultisample, Self.samples, .renderTarget)
            // Kept by the chip for the length of a picture and never written to memory, where it can.
            d.storageMode = device.supportsFamily(.apple1) ? .memoryless : .private
            return device.makeTexture(descriptor: d)
        }
        (colors, depths) = (make(Self.format), make(.depth32Float))
        guard colors != nil, depths != nil else { colors = nil; return false }
        let c = pass.colorAttachments[0]!
        (c.texture, c.loadAction, c.storeAction) = (colors, .clear, .multisampleResolve)
        c.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        (pass.depthAttachment.texture, pass.depthAttachment.loadAction, pass.depthAttachment.storeAction, pass.depthAttachment.clearDepth) = (depths, .clear, .dontCare, 1)
        return true
    }

    /// One picture into a texture. The buffer comes back so the caller can show it or wait for it.
    private func draw(_ m: MacMoment, into out: MTLTexture) -> MTLCommandBuffer? {
        guard targets(out.width, out.height), let work = queue.makeCommandBuffer() else { return nil }
        let c = pass.colorAttachments[0]!
        c.resolveTexture = out
        defer { c.resolveTexture = nil } // Never retain a drawable between frames.
        guard let e = work.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        // The lid is behind everything as seen from its display's side, and before everything from its back:
        // from behind the Mac, and from the front once it is nearly shut.
        let eye = m.camera.eye, stands = Self.lid(m.lid), isBehind = (stands.inverse * SIMD4(eye, 1)).y < 0
        var world = World(view: m.camera.matrix(Float(out.width) / Float(max(out.height, 1))), lid: stands, eye: SIMD4(eye, 1),
                          clock: SIMD4(m.seconds, m.turns.x, m.turns.y, m.pulse), pick: SIMD4(m.part, m.place, m.dim, 0),
                          look: SIMD4(m.isDark ? 1 : 0, m.shell, Float(max(out.width, 1)) > 900 ? 1.5 : 1, isBehind ? 0.25 + 0.45 * m.shell : 1))
        e.setVertexBytes(&world, length: MemoryLayout<World>.stride, index: 1)
        e.setFragmentBytes(&world, length: MemoryLayout<World>.stride, index: 1)
        e.setFragmentBytes(shapes.display, length: MemoryLayout<Float>.stride * shapes.display.count, index: 3)
        func put(_ name: String, _ n: Int, corners: Int32) {
            guard n > 0, let b = buffers[name], let mesh = mesh(Int(corners), tube: name == "tubes") else { return }
            var s = corners
            e.setVertexBuffer(b, offset: 0, index: 0)
            e.setVertexBytes(&s, length: 4, index: 2)
            e.drawIndexedPrimitives(type: .triangle, indexCount: mesh.length / 2, indexType: .uint16, indexBuffer: mesh, indexBufferOffset: 0, instanceCount: n)
        }
        e.setDepthStencilState(writes)
        e.setRenderPipelineState(slabs)
        put("solid", shapes.solid.count, corners: 7)
        put("small", shapes.small.count, corners: 1)
        e.setRenderPipelineState(tubes)
        put("tubes", shapes.tubes.count, corners: 22)
        e.setDepthStencilState(reads)
        e.setRenderPipelineState(slabs)
        if !isBehind { put("lid", shapes.lid.count, corners: 6) }
        put("light", shapes.light.count, corners: 7)
        put("glass", shapes.glass.count, corners: 4)
        if isBehind { put("lid", shapes.lid.count, corners: 6) }
        e.endEncoding()
        return work
    }

    /// A picture kept as an image, for the tests and for a view being drawn to a file.
    func picture(_ s: MacShapes, _ m: MacMoment, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        (d.usage, d.storageMode) = ([.renderTarget, .shaderRead], .shared)
        guard let out = device.makeTexture(descriptor: d), let work = picture(s, m, into: out) else { return nil }
        work.commit()
        work.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        out.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
        }
    }
}
