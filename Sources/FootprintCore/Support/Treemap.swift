import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Squarified treemap layout: every rectangle's area is proportional to its value, and rectangles
/// stay close to squares, so that they are easy to compare and to click.
public enum Treemap {
    /// - Parameter values: Positive values in descending order.
    /// - Returns: One rectangle for each value, in the same order.
    public static func layout(_ values: [Double], in bounds: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, bounds.width > 0, bounds.height > 0 else {
            return values.map { _ in .zero }
        }
        let scale = Double(bounds.width) * Double(bounds.height) / total
        let areas = values.map { max(0, $0) * scale }

        var result: [CGRect] = []
        result.reserveCapacity(values.count)
        var free = bounds
        var start = 0
        while start < areas.count {
            let side = Double(min(free.width, free.height))
            guard side > 0 else {
                result.append(contentsOf: areas[start...].map { _ in CGRect(origin: free.origin, size: .zero) })
                break
            }
            var end = start + 1
            var sum = areas[start]
            var worst = worstRatio(first: areas[start], last: areas[start], sum: sum, side: side)
            while end < areas.count {
                let nextSum = sum + areas[end]
                let next = worstRatio(first: areas[start], last: areas[end], sum: nextSum, side: side)
                if next > worst { break }
                (sum, worst) = (nextSum, next)
                end += 1
            }
            place(areas[start..<end], sum: sum, in: &free, result: &result)
            start = end
        }
        return result
    }

    private static func worstRatio(first: Double, last: Double, sum: Double, side: Double) -> Double {
        guard sum > 0, last > 0 else { return .infinity }
        let side2 = side * side
        let sum2 = sum * sum
        return max(side2 * first / sum2, sum2 / (side2 * last))
    }

    private static func place(
        _ areas: ArraySlice<Double>, sum: Double, in free: inout CGRect, result: inout [CGRect]
    ) {
        guard sum > 0 else {
            result.append(contentsOf: areas.map { _ in CGRect(origin: free.origin, size: .zero) })
            return
        }
        if free.width >= free.height {
            let width = min(free.width, CGFloat(sum) / free.height)
            var y = free.minY
            for area in areas {
                let height = CGFloat(area / sum) * free.height
                result.append(CGRect(x: free.minX, y: y, width: width, height: height))
                y += height
            }
            free = CGRect(
                x: free.minX + width, y: free.minY, width: max(0, free.width - width),
                height: free.height)
        } else {
            let height = min(free.height, CGFloat(sum) / free.width)
            var x = free.minX
            for area in areas {
                let width = CGFloat(area / sum) * free.width
                result.append(CGRect(x: x, y: free.minY, width: width, height: height))
                x += width
            }
            free = CGRect(
                x: free.minX, y: free.minY + height, width: free.width,
                height: max(0, free.height - height))
        }
    }
}
