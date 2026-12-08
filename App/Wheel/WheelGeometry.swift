import Foundation

/// The shape of the wheel: a cancel circle in the middle, and a ring of slices around it.
///
/// Points are measured from the wheel's centre with y pointing up, as AppKit measures them.
/// Angles are measured clockwise from the top, so slice 0 sits at 12 o'clock.
struct WheelGeometry: Equatable {
    /// What is under a point.
    enum Target: Equatable {
        /// The middle, where a drop cancels.
        case centre
        case slice(Int)
        /// Beyond the ring.
        case outside
    }

    let sliceCount: Int
    var innerRadius = 56.0
    var outerRadius = 168.0

    /// The angle each slice spans, in radians.
    var sliceAngle: Double { 2 * .pi / Double(max(sliceCount, 1)) }

    func target(at point: CGPoint) -> Target {
        let distance = (point.x * point.x + point.y * point.y).squareRoot()
        if distance < innerRadius { return .centre }
        if distance > outerRadius || sliceCount == 0 { return .outside }

        // atan2(x, y) is 0 straight up and grows clockwise, which is how the slices are laid out.
        var angle = atan2(Double(point.x), Double(point.y))
        if angle < 0 { angle += 2 * .pi }
        // Slice 0 is centred on the top, so shift by half a slice before dividing.
        let shifted = (angle + sliceAngle / 2).truncatingRemainder(dividingBy: 2 * .pi)
        return .slice(Int(shifted / sliceAngle) % sliceCount)
    }

    /// The angle through the middle of slice `index`.
    func middleAngle(of index: Int) -> Double {
        Double(index) * sliceAngle
    }
}
