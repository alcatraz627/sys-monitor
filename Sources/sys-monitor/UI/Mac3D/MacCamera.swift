import CoreGraphics
import simd

/// Where the eye stands round the Mac, and what a point on the screen looks at.
///
/// The Mac lies on its base with its middle at nought: x to the right, y up and z
/// towards the person using it, in millimetres.
struct MacCamera: Equatable {
    /// Round the Mac, 0 in front of it, and up from the desk, in radians.
    var yaw: Float = 0
    var pitch: Float = 0.8
    /// How far the eye is from what it looks at.
    var distance: Float = 700
    var target = SIMD3<Float>(0, 0, 0)

    /// How it is first seen: from the left of the person using it, and above.
    static let rest = MacCamera(yaw: -0.42, pitch: 0.87, distance: 800, target: SIMD3(0, 48, -26))
    static let lens: Float = 0.52                    // the angle seen from top to bottom
    static let pitches: ClosedRange<Float> = 0.12...1.52
    static let distances: ClosedRange<Float> = 44...1_100

    var eye: SIMD3<Float> { target + SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance }

    /// Kept to what is worth looking at: never from under the desk, never lost past the edge.
    func held() -> MacCamera {
        var c = self
        c.pitch = min(max(pitch, Self.pitches.lowerBound), Self.pitches.upperBound)
        c.distance = min(max(distance, Self.distances.lowerBound), Self.distances.upperBound)
        c.target = simd_clamp(target, SIMD3(-240, -60, -240), SIMD3(240, 240, 190))
        c.yaw = remainder(yaw, 2 * .pi)
        return c
    }

    var ahead: SIMD3<Float> { axes.ahead }
    private var axes: (right: SIMD3<Float>, up: SIMD3<Float>, ahead: SIMD3<Float>) {
        let ahead = normalize(target - eye), right = normalize(cross(ahead, SIMD3(0, 1, 0)))
        return (right, cross(right, ahead), ahead)
    }

    /// Takes a place in the Mac to a place in the picture.
    func matrix(_ aspect: Float) -> simd_float4x4 {
        let (r, u, f) = axes, e = eye, near: Float = 8, far: Float = 3_000, k = 1 / tan(Self.lens / 2)
        let view = simd_float4x4(SIMD4(r.x, u.x, -f.x, 0), SIMD4(r.y, u.y, -f.y, 0), SIMD4(r.z, u.z, -f.z, 0), SIMD4(-dot(r, e), -dot(u, e), dot(f, e), 1))
        let lens = simd_float4x4(SIMD4(k / aspect, 0, 0, 0), SIMD4(0, k, 0, 0), SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0))
        return lens * view
    }

    /// Where a place in the Mac is in a picture of this size, or nil behind the eye.
    func point(_ p: SIMD3<Float>, in size: CGSize) -> CGPoint? {
        let q = matrix(Float(size.width / max(size.height, 1))) * SIMD4(p, 1)
        guard q.w > 1 else { return nil }
        return CGPoint(x: CGFloat(q.x / q.w + 1) / 2 * size.width, y: CGFloat(1 - q.y / q.w) / 2 * size.height)
    }
    /// How many points a millimetre takes up at that place.
    func scale(at p: SIMD3<Float>, in size: CGSize) -> CGFloat { size.height / CGFloat(2 * tan(Self.lens / 2) * max(dot(p - eye, axes.ahead), 1)) }

    /// The way the eye looks through a point of the picture.
    func ray(_ p: CGPoint, in size: CGSize) -> SIMD3<Float> {
        let (r, u, f) = axes, t = tan(Self.lens / 2), x = Float(p.x / size.width * 2 - 1) * t * Float(size.width / max(size.height, 1)), y = Float(1 - p.y / size.height * 2) * t
        return normalize(f + r * x + u * y)
    }

    /// The same way of looking, from as near as takes in all of these places.
    func fitted(_ places: [SIMD3<Float>], aspect: Float, margin: Float = 0.96) -> MacCamera {
        var c = self
        for _ in 0..<8 {
            let m = c.matrix(aspect), q = places.map { m * SIMD4($0, 1) }.map { SIMD2($0.x, $0.y) / max($0.w, 1) }
            let low = q.reduce(SIMD2(repeating: .infinity), simd_min), high = q.reduce(SIMD2(repeating: -.infinity), simd_max)
            let (r, u, _) = c.axes, middle = (low + high) / 2, half = simd_reduce_max((high - low) / 2), reach = c.distance * tan(Self.lens / 2)
            c.target += r * middle.x * reach * aspect + u * middle.y * reach
            c.distance *= half / margin
        }
        return c
    }

    /// Part of the way from here to there, the short way round.
    func towards(_ c: MacCamera, _ t: Float) -> MacCamera {
        MacCamera(yaw: yaw + remainder(c.yaw - yaw, 2 * .pi) * t, pitch: pitch + (c.pitch - pitch) * t,
                  // By the same share each step, so going close is as even as coming back.
                  distance: distance * pow(c.distance / distance, t), target: target + (c.target - target) * t)
    }
}

extension MacCamera {
    /// How far along a ray it meets a box, or nil when it goes past.
    static func hit(_ from: SIMD3<Float>, _ way: SIMD3<Float>, middle: SIMD3<Float>, size: SIMD3<Float>) -> Float? {
        let a = (middle - size / 2 - from) / way, b = (middle + size / 2 - from) / way
        let near = simd_reduce_max(simd_min(a, b)), far = simd_reduce_min(simd_max(a, b))
        return far >= max(near, 0) ? max(near, 0) : nil
    }
}
