cask "blouncher" do
  version "0.8.1"
  sha256 "c8b3e1875bf4da021a4b769d198d4bd2003091d22a8bac1a736f9abb6c6261aa"

  url "https://github.com/vladskrypchenko/Blood-Launcher/releases/download/v#{version}/Blouncher-#{version}-arm64.zip"
  name "Blouncher"
  desc "Launcher with clipboard history, dictation, translation and keep-awake"
  homepage "https://github.com/vladskrypchenko/Blood-Launcher"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Blouncher.app"

  uninstall quit: "dev.blouncher.app"

  zap trash: [
    "~/.config/blouncher",
    "~/Library/Application Support/Blouncher",
  ]

  caveats <<~EOS
    Blouncher is not notarized by Apple, so macOS blocks the first launch.
    Allow it in System Settings > Privacy & Security > Open Anyway.
  EOS
end
