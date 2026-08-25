class PixelPet < Formula
  desc "Pixel-art desktop pet that walks around and perches on your windows"
  homepage "https://github.com/123yogin/pixel-pet"
  url "https://github.com/123yogin/pixel-pet/archive/refs/tags/v2.0.0.tar.gz"
  sha256 "8bf3b03db48dc14bfb1547474d634069810d9cb8f933537f2c392124441a52f0"
  license "MIT"
  head "https://github.com/123yogin/pixel-pet.git", branch: "main"

  # Builds with the Swift toolchain from the Command Line Tools, which Homebrew
  # already requires — deliberately no `depends_on xcode:`, which would force a
  # full 15GB Xcode.app install on people who do not have one.
  # Sonoma, not Ventura: Package.swift requires .macOS(.v14) for
  # NSView.displayLink (ADR-0002). With :ventura here a Ventura user passed the
  # guard and then hit a compile failure halfway through `brew install`.
  depends_on macos: :sonoma

  def install
    # Compiles from source on the user's own Mac, which sidesteps Gatekeeper
    # entirely — no Apple Developer account or notarisation needed.
    system "./Scripts/build-app.sh", buildpath/"dist"

    prefix.install "dist/PixelPet.app"
    bin.install_symlink prefix/"PixelPet.app/Contents/MacOS/PixelPet" => "pixel-pet"
  end

  service do
    run [opt_prefix/"PixelPet.app/Contents/MacOS/PixelPet"]
    keep_alive true
    log_path var/"log/pixel-pet.log"
    error_log_path var/"log/pixel-pet.log"
  end

  def caveats
    <<~EOS
      Start your pet:
        pixel-pet &

      Keep it around after every login:
        brew services start pixel-pet

      The pet appears at the bottom of your screen with a paw print (#{"\u{1F43E}"}) in the
      menu bar. Right-click the pet itself to choose a different animal, run
      actions, or have it sit on a window edge.

      Drop your own artwork in here to override the built-in sprites:
        ~/Library/Application Support/PixelPet/Assets
    EOS
  end

  test do
    executable = prefix/"PixelPet.app/Contents/MacOS/PixelPet"
    assert_predicate executable, :exist?
    assert_predicate executable, :executable?

    plist = (prefix/"PixelPet.app/Contents/Info.plist").read
    assert_match "com.pixelpet.app", plist
    # A menu bar app must not claim a Dock tile.
    assert_match "LSUIElement", plist
  end
end
