import Foundation
import simd

/// A single plan is shared by all frames of one notification, including
/// the capture-free preview. Coordinates are normalized from the top left.
struct DropPattern {
    // Each Metal float4 contains the impact position, start time and strength.
    let drops: [SIMD4<Float>]

    init(drops: [SIMD4<Float>]) {
        precondition((1...3).contains(drops.count))
        self.drops = drops
    }

    static func random() -> DropPattern {
        let roll = Int.random(in: 0..<100)
        let count = roll < 55 ? 1 : (roll < 85 ? 2 : 3)
        var impacts = [SIMD4<Float>(1 - .random(in: 0.08...0.11), .random(in: 0.075...0.105), 0, 1)]
        for index in 1..<count {
            // Sample nearby positions, keeping the centers distinct even
            // when two smaller drops follow the first in quick succession.
            var point = SIMD2<Float>.zero
            var bestDistance: Float = -1
            for _ in 0..<16 {
                let candidate = SIMD2<Float>(.random(in: 0.76...0.95), .random(in: 0.05...0.22))
                let distance = impacts.map { simd_distance(candidate, SIMD2($0.x, $0.y)) }.min()!
                if distance > bestDistance {
                    point = candidate
                    bestDistance = distance
                }
                if distance >= 0.09 { break }
            }
            let delay = impacts[index - 1].z + Float.random(in: 0.17...0.29)
            let strength = Float.random(in: index == 1 ? 0.58...0.72 : 0.40...0.54)
            impacts.append(SIMD4(point.x, point.y, delay, strength))
        }
        return DropPattern(drops: impacts)
    }
}
