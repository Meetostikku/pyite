# Homebrew formula for PYITE (roadmap: one-step installers, step 3). It lives in the tap repository
# homebrew-pyite as Formula/pyite.rb; this copy is the source. packaging/homebrew/bump.sh sets url and sha256
# from a release tarball. Install: brew install meetostikku/pyite/pyite, then pyite up.
class Pyite < Formula
  desc "Hands-on labs for networking, Linux, security and more, in one local VM"
  homepage "https://github.com/Meetostikku/pyite"
  url "https://github.com/Meetostikku/pyite/releases/download/v0.0.0/pyite-0.0.0.tar.gz"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"
  license all_of: ["Apache-2.0", "CC-BY-SA-4.0"]

  depends_on "lima"

  def install
    # the whole release tree; `pyite up` copies it into ~/PYITE (the VM mounts that folder, and an upgrade
    # must not move it), keeping progress, packs and videos there
    libexec.install Dir["*"]
    bin.install_symlink libexec/"packaging/pyite"
  end

  def caveats
    <<~EOS
      Set up PYITE's VM (a few questions, then a download of a few GB):
        pyite up
      After brew upgrade pyite, run pyite up again to install the new release.
      PYITE keeps its files, your progress and your labs in ~/PYITE.
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/pyite version")
  end
end
