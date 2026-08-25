import AppKit
import CoreGraphics

/// `NSImage` adapter over the indexed art pipeline.
///
/// This used to be the pipeline: 1,025 lines of `CGContext` rectangle fills, seven
/// flat colors per skin, and a foot-inset measurement that went through a TIFF
/// representation. The drawing moved to `SpriteComposer` (same poses, ported cell
/// for cell), the colors to `MasterPalette`, and the measurement to an integer scan
/// of the grid. What is left here is the two things the SwiftUI view still needs —
/// an `NSImage` and a foot inset in points — plus the custom-PNG override, which is
/// a shipped feature and the one path that genuinely cannot go through a grid.
///
/// This type is a migration shim and is expected to be deleted once the stage is
/// driven by `PetLayer` and `SpriteRenderer.Frame` directly; a `CALayer` wants the
/// `CGImage` this wraps, so going through `NSImage` at that point is pure overhead.
@MainActor
public final class PixelArtGenerator {
    public static let shared = PixelArtGenerator()

    private let renderer = SpriteRenderer.shared

    private var customImageCache: [String: NSImage] = [:]
    private var customFootInsetCache: [String: CGFloat] = [:]

    /// Upscaled `NSImage`s, keyed including the rendered size.
    ///
    /// `SpriteRenderer` already caches the 1:1 `CGImage`, but the upscale to the
    /// rendered size is a `lockFocus`/`draw`/`unlockFocus` round trip that allocates
    /// a fresh backing store every time. The caller here is a SwiftUI view redrawing
    /// at the animation tick, so without this cache that round trip happens ~30
    /// times a second forever — which measured as ~2 pp of idle CPU and steady
    /// resident growth. Unlike the `CGImage` cache this one *is* size-dependent,
    /// because the bitmap is the scaled one.
    private var upscaledCache: [String: NSImage] = [:]

    private init() {}

    /// Folders searched for hand-drawn PNG overrides, in priority order: the
    /// user's own folder first, then anything shipped inside the app bundle,
    /// then an `Assets` folder beside the working directory for source checkouts.
    private lazy var assetSearchPaths: [String] = {
        var paths: [String] = []
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            paths.append(support.appendingPathComponent("PixelPet/Assets").path)
        }
        if let resources = Bundle.main.resourceURL {
            paths.append(resources.appendingPathComponent("Assets").path)
        }
        paths.append((FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("Assets"))
        return paths
    }()

    private func customImage(for state: PetState, skin: PetSkin, frameIndex: Int) -> NSImage? {
        let fileName = "\(skin.rawValue)_\(state.rawValue)_\(frameIndex).png"
        if let cached = customImageCache[fileName] { return cached }

        for directory in assetSearchPaths {
            let candidate = (directory as NSString).appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: candidate),
               let image = NSImage(contentsOfFile: candidate) {
                customImageCache[fileName] = image
                return image
            }
        }
        return nil
    }

    // MARK: - Sprites

    public func sprite(
        for state: PetState,
        skin: PetSkin = .orangeCat,
        frameIndex: Int,
        size: CGFloat = 96.0
    ) -> NSImage {
        if let custom = customImage(for: state, skin: skin, frameIndex: frameIndex) {
            return custom
        }

        let key = "\(skin.rawValue)_\(state.rawValue)_\(frameIndex)_\(Int(size))"
        if let cached = upscaledCache[key] { return cached }

        guard let frame = renderer.frame(skin: skin, state: state, frame: frameIndex) else {
            // An empty pose is a bug upstream, not a reason to crash a running pet;
            // `SpriteComposerTests.everyFrameOfEverySkinDrawsSomething` is the guard.
            return NSImage(size: CGSize(width: size, height: size))
        }

        let image = Self.upscaled(frame.sprite, to: size)
        upscaledCache[key] = image
        return image
    }

    /// Nearest-neighbour blit from the 1:1 rasterization up to the rendered size.
    ///
    /// Both flags matter and for the same reason: pixel art resampled with any
    /// interpolation stops being pixel art, because the hard cell edges the whole
    /// idiom rests on get smeared into gradients. `PetLayer` gets this from its
    /// `.nearest` filters; an `NSImage` has to ask.
    private static func upscaled(_ image: CGImage, to size: CGFloat) -> NSImage {
        let canvas = NSImage(size: CGSize(width: size, height: size))
        canvas.lockFocus()
        defer { canvas.unlockFocus() }

        guard let ctx = NSGraphicsContext.current?.cgContext else { return canvas }
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        return canvas
    }

    // MARK: - Foot placement

    /// Points of empty canvas between the bottom of the sprite and its lowest drawn
    /// pixel. Subtract from a surface's height to put the pet's feet exactly on that
    /// surface rather than floating above it.
    ///
    /// For procedural sprites this is an integer scan of the grid we already built,
    /// which is what `SpriteGrid.footInsetCells` exists for. v1 answered the same
    /// question by rendering to an `NSBitmapImageRep` and calling `colorAt(x:y:)` per
    /// pixel — correct, but slow enough that it needed its own cache, and it went
    /// through a TIFF round-trip to get there.
    ///
    /// Custom PNGs still take the slow path, because a user-supplied bitmap has no
    /// grid to scan.
    public func footInset(for state: PetState, skin: PetSkin, size: CGFloat) -> CGFloat {
        if let custom = customImage(for: state, skin: skin, frameIndex: 0) {
            return customFootInset(custom, state: state, skin: skin, size: size)
        }

        guard let frame = renderer.frame(skin: skin, state: state, frame: 0) else { return 0 }
        return CGFloat(frame.footInsetCells) * (size / CGFloat(frame.gridSide))
    }

    private func customFootInset(
        _ image: NSImage,
        state: PetState,
        skin: PetSkin,
        size: CGFloat
    ) -> CGFloat {
        let key = "\(skin.rawValue)_\(state.rawValue)_\(Int(size))"
        if let cached = customFootInsetCache[key] { return cached }

        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              rep.pixelsHigh > 0 else {
            customFootInsetCache[key] = 0
            return 0
        }

        var emptyRows = 0
        // `colorAt` uses a top-left origin, so walk upward from the last row.
        rowScan: for row in stride(from: rep.pixelsHigh - 1, through: 0, by: -1) {
            for column in 0..<rep.pixelsWide {
                // 0.05 rather than 0: PNG exporters routinely leave a hair of alpha
                // in nominally empty rows, and treating that as ground would make the
                // pet hover.
                if let color = rep.colorAt(x: column, y: row), color.alphaComponent > 0.05 {
                    break rowScan
                }
            }
            emptyRows += 1
        }

        let inset = CGFloat(emptyRows) * (size / CGFloat(rep.pixelsHigh))
        customFootInsetCache[key] = inset
        return inset
    }
}
