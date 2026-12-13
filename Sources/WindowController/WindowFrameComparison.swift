import CoreGraphics

/// Use the same tolerance to judge a frame write, retry it, and detect a later reversal.
func originsRoughlyEqual(_ lhs: CGPoint, _ rhs: CGPoint, tolerance: CGFloat = 2) -> Bool {
    abs(lhs.x - rhs.x) <= tolerance && abs(lhs.y - rhs.y) <= tolerance
}

func sizesRoughlyEqual(_ lhs: CGSize, _ rhs: CGSize, tolerance: CGFloat = 2) -> Bool {
    abs(lhs.width - rhs.width) <= tolerance && abs(lhs.height - rhs.height) <= tolerance
}

func framesRoughlyEqual(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 2) -> Bool {
    originsRoughlyEqual(lhs.origin, rhs.origin, tolerance: tolerance)
        && sizesRoughlyEqual(lhs.size, rhs.size, tolerance: tolerance)
}
