cask "blouncher" do
  version "0.2.0"
  sha256 "a54ce7649ddb7fcb87bad271c922cb2c16db11556a9520af4cea7f1456efd3c0"

  url "https://github.com/vladskrypchenko/blouncher/releases/download/v#{version}/Blouncher-#{version}-arm64.zip"
  name "Blouncher"
  desc "Small launcher with clipboard history, dictation, translation and a keep-awake mode"
  homepage "https://github.com/vladskrypchenko/blouncher"

  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Blouncher.app"

  uninstall quit: "dev.blouncher.app"

  zap trash: "~/Library/Application Support/Blouncher"

  caveats <<~EOS
    Blouncher is not notarized by Apple, so macOS blocks the first launch.
    Allow it in System Settings > Privacy & Security > Open Anyway.
  EOS
end
