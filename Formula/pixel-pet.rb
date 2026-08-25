class PixelPet < Formula
  desc "Pixel-art desktop pet that walks around and perches on your windows"
  homepage "https://github.com/123yogin/pixel-pet"
  url "https://github.com/123yogin/pixel-pet/archive/refs/tags/v2.1.1.tar.gz"
  sha256 "5eaee296e8f8eddac1f1d50e87355a7b8c6da934b0fa02159a844cd4b7669169"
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
    # `crashed: true`, not `true`. Plain `keep_alive true` means launchd relaunches
    # the app whenever it exits *for any reason* — including the user choosing Quit
    # from the menu. The pet would disappear for a second and come straight back,
    # so the one control that is meant to turn it off did nothing. This restarts it
    # only if it exits abnormally.
    keep_alive crashed: true
    log_path var/"log/pixel-pet.log"
    error_log_path var/"log/pixel-pet.log"
  end

  def caveats
    <<~EOS
      Launch it by double-clicking the app. Put it somewhere Finder and Spotlight
      can see it:
        ln -sfn #{opt_prefix}/PixelPet.app ~/Applications/PixelPet.app

      Or start it from here:
        pixel-pet &

      To quit: right-click its Dock icon and choose Quit, or press Cmd-Q.

      Keep it around after every login:
        brew services start pixel-pet

      The pet appears at the bottom of your screen, with a paw print in the menu
      bar and an icon in the Dock. Right-click the pet itself to switch pet, turn
      on "Stay Where I Put It", toggle perching on window edges, or reset its
      position.

      Drop your own artwork in here to override the built-in sprites:
        ~/Library/Application Support/PixelPet/Assets
    EOS
  end

  test do
    executable = prefix/"PixelPet.app/Contents/MacOS/PixelPet"
    assert_path_exists executable
    assert_predicate executable, :executable?

    plist = (prefix/"PixelPet.app/Contents/Info.plist").read
    assert_match "com.pixelpet.app", plist
    # The app deliberately *does* claim a Dock tile, so that right-click -> Quit
    # works. An LSUIElement key here would take that away again.
    refute_match "LSUIElement", plist
    assert_match "14.0", plist
  end
end
