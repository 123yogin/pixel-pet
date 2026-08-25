import AppKit

/// A horizontal surface the pet can stand on — the top edge of an on-screen window.
/// Coordinates are AppKit screen coordinates (origin bottom-left, y growing upward).
public struct WindowLedge: Equatable, Sendable {
    public let windowNumber: Int
    public let minX: CGFloat
    public let maxX: CGFloat
    public let y: CGFloat

    public func supports(x: CGFloat) -> Bool {
        x >= minX && x <= maxX
    }

    /// Distance from a point to the nearest spot on this ledge.
    public func distance(to point: CGPoint) -> CGFloat {
        let clampedX = min(max(point.x, minX), maxX)
        return hypot(clampedX - point.x, y - point.y)
    }
}

/// Turns the on-screen window list into ledges the pet can perch on.
///
/// This reads only window *bounds*, which Quartz exposes without any Screen
/// Recording permission — window titles would need one, so we never ask for them.
public enum WindowLedgeFinder {
    /// Ignore windows too small to be a believable perch.
    private static let minimumWidth: CGFloat = 90
    private static let minimumHeight: CGFloat = 50

    /// - Parameter screens: the display layout to flip against, snapshotted by the
    ///   caller on the main thread.
    ///
    /// Taking the screens as a parameter rather than reading `NSScreen` here fixes two
    /// bugs at once. v1 did `NSScreen.screens.first?.frame.maxY`, which is
    /// **the wrong reference** — the flip is anchored to the screen whose origin is
    /// `(0, 0)`, and `screens.first` is merely the first element of an array whose
    /// order nothing guarantees. It is correct on a laptop by accident and wrong the
    /// moment a second display is placed above the primary, which is exactly the case
    /// nobody tests. `Geometry.flipReferenceY` picks the right screen, and is the only
    /// coordinate flip in the codebase.
    ///
    /// The second bug is that this runs on a `.utility` queue —
    /// `WindowObserver.refresh()` dispatches it — and `NSScreen` is main-thread-only.
    public static func currentLedges(screens: [ScreenInfo]) -> [WindowLedge] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let entries = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: AnyObject]]
        else { return [] }

        let ownPID = Int(ProcessInfo.processInfo.processIdentifier)
        var ledges: [WindowLedge] = []

        for entry in entries {
            // Layer 0 is the ordinary document-window layer: no menu bar, Dock, or floating panels.
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int, pid != ownPID else { continue }
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha < 0.15 { continue }

            guard let number = entry[kCGWindowNumber as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            guard bounds.width >= minimumWidth, bounds.height >= minimumHeight else { continue }

            // Quartz measures y downward from the top of the zero screen; AppKit
            // measures upward. `Geometry` owns that conversion — see its doc comment
            // for why concentrating it there is what made this bug fixable once.
            let topEdgeY = Geometry.appKitY(fromQuartzY: bounds.minY, screens: screens)

            ledges.append(
                WindowLedge(
                    windowNumber: number,
                    minX: bounds.minX,
                    maxX: bounds.maxX,
                    y: topEdgeY
                )
            )
        }

        return ledges
    }
}
