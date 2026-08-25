import AppKit
import PixelPetKit

// Renders the app icon from the pet's own pixel art, so the icon can never
// drift out of sync with the sprites. Writes a .iconset folder; the build
// script hands it to iconutil.

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "PixelPet.iconset"
try? FileManager.default.createDirectory(atPath: outputPath, withIntermediateDirectories: true)

/// macOS icon grid: the artwork sits inside a rounded square with a margin.
///
/// `@MainActor` because `PixelArtGenerator` is a main-actor singleton — it holds
/// a mutable sprite cache. This tool is single-threaded, so we simply run the
/// whole render on the main actor.
@MainActor
func renderIcon(side: CGFloat) -> NSImage {
    let image = NSImage(size: CGSize(width: side, height: side))
    image.lockFocus()

    let inset = side * 0.06
    let rect = CGRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
    let corner = rect.width * 0.22

    let background = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
    NSGradient(
        starting: NSColor(red: 0.36, green: 0.72, blue: 0.94, alpha: 1.0),
        ending: NSColor(red: 0.20, green: 0.44, blue: 0.78, alpha: 1.0)
    )?.draw(in: background, angle: -90)

    // A ground line for the pet to stand on
    NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22).setFill()
    let groundHeight = rect.height * 0.16
    let ground = NSBezierPath(
        roundedRect: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: groundHeight),
        xRadius: corner * 0.5, yRadius: corner * 0.5
    )
    background.addClip()
    ground.fill()

    // The pet itself, sized to fill most of the tile
    let spriteSide = (rect.width * 0.78).rounded()
    let sprite = PixelArtGenerator.shared.sprite(for: .idle, skin: .orangeCat, frameIndex: 0, size: spriteSide)
    let footInset = PixelArtGenerator.shared.footInset(for: .idle, skin: .orangeCat, size: spriteSide)
    sprite.draw(
        at: CGPoint(
            x: rect.midX - spriteSide / 2,
            y: rect.minY + groundHeight * 0.55 - footInset
        ),
        from: .zero,
        operation: .sourceOver,
        fraction: 1.0
    )

    image.unlockFocus()
    return image
}

func write(_ image: NSImage, to name: String) {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write("failed to encode \(name)\n".data(using: .utf8)!)
        exit(1)
    }
    let url = URL(fileURLWithPath: outputPath).appendingPathComponent(name)
    try! png.write(to: url)
}

// The exact set `iconutil` expects.
MainActor.assumeIsolated {
    for base in [16, 32, 128, 256, 512] {
        write(renderIcon(side: CGFloat(base)), to: "icon_\(base)x\(base).png")
        write(renderIcon(side: CGFloat(base * 2)), to: "icon_\(base)x\(base)@2x.png")
    }
}

print("wrote iconset to \(outputPath)")
