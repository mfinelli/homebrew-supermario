class VirtViewer < Formula
  desc "Tool for connecting to the graphical display of virtual machines"
  homepage "https://gitlab.com/virt-viewer/virt-viewer"
  url "https://gitlab.com/virt-viewer/virt-viewer/-/archive/a634fa8d9fbc59b093f2f07110b2c867f622599d/virt-viewer-a634fa8d9fbc59b093f2f07110b2c867f622599d.tar.gz"
  version "11.0"
  sha256 "779d5b30f3231d39ce681c7fa6344cca5755fda0448164692d52e61f8724dc22"
  license "GPL-2.0-or-later"
  head "https://gitlab.com/virt-viewer/virt-viewer.git", branch: "master"

  bottle do
    root_url "https://github.com/mfinelli/homebrew-supermario/releases/download/virt-viewer-11.0"
    sha256 arm64_golden_gate: "a27a2ef19b6b78f60fed9301749bdf4ba801946d2bf4687e67011295a9331277"
    sha256 arm64_tahoe:       "754efdb1d340aa61b048b0e517441db1eb7b62fe3156a9d8217da12da2bafa1d"
    sha256 arm64_sequoia:     "4f760fd50a2dfdc6024254c5872b3ecca5210120d1b9d1a02669d568b9d5fa10"
    sha256 x86_64_linux:      "e0ee043121b39ec7c73a664f1de7fef7bb4b687597e1ec63162cfce1b8d4fe15"
  end

  depends_on "gettext" => :build
  depends_on "meson" => :build
  depends_on "ninja" => :build
  depends_on "pkgconf" => :build
  depends_on "spice-protocol" => :build

  depends_on "desktop-file-utils"
  depends_on "gdk-pixbuf"
  depends_on "glib"
  depends_on "gtk+3"
  depends_on "gtk-vnc"
  depends_on "hicolor-icon-theme"
  depends_on "libgovirt"
  depends_on "librest"
  depends_on "libvirt"
  depends_on "libvirt-glib"
  depends_on "pango"
  depends_on "shared-mime-info"
  depends_on "spice-gtk"
  depends_on "vte3"

  uses_from_macos "pod2man" => :build
  uses_from_macos "python" => :build
  uses_from_macos "libxml2"

  on_macos do
    depends_on "gettext"
  end

  on_linux do
    depends_on "xorg-server" => :test
  end

  deny_network_access!

  def install
    # The Meson post-install hook updates the icon, MIME and desktop caches in
    # the keg. Let `post_install_steps` do that instead.
    ENV["DESTDIR"] = "/"
    # The link RUNPATH is huge and loses entries when it is rewritten on install,
    # which leaves `libxml2` unresolved, so keep the prefix `lib` in the link line.
    ENV.append "LDFLAGS", "-Wl,-rpath,#{HOMEBREW_PREFIX}/lib" if OS.linux?

    system "meson", "setup", "build",
                    "-Dbash_completion=disabled",
                    "-Dlibvirt=enabled",
                    "-Dovirt=enabled",
                    "-Dspice=enabled",
                    "-Dvnc=enabled",
                    "-Dvte=enabled",
                    *std_meson_args
    system "meson", "compile", "-C", "build", "--verbose"
    system "meson", "install", "-C", "build"

    bash_completion.install "bash-completion/virt-viewer"
  end

  post_install_steps do
    update_gtk_icon_cache
    update_mime_database
    update_desktop_database
  end

  test do
    assert_match "libgovirt", shell_output("#{bin}/remote-viewer --ovirt-version")
    assert_match "--spice-ca-file", shell_output("#{bin}/virt-viewer --help-spice")

    return unless OS.linux?

    require "pty"
    require "timeout"

    # Drive the libvirt test driver (no daemon or VM required) and check that
    # the VNC graphics address from the domain XML is turned into a connection
    # attempt, using a throwaway Xvfb display for the GTK main window.
    (testpath/"node.xml").write <<~XML
      <node>
        <domain type='test'>
          <name>brewtest</name>
          <uuid>6695eb01-f6a4-8304-79aa-97f2502e1940</uuid>
          <memory>1048576</memory>
          <os><type>hvm</type></os>
          <devices>
            <graphics type='vnc' port='5910' listen='127.0.0.1' autoport='no'/>
          </devices>
        </domain>
      </node>
    XML

    pids = []
    IO.pipe do |read_io, write_io|
      pids << spawn(formula_opt_bin("xorg-server")/"Xvfb", "-displayfd", write_io.fileno.to_s, write_io => write_io)
      write_io.close
      ENV["DISPLAY"] = ":#{read_io.read.strip}"
    end

    # `virt-viewer` keeps running while it waits for the display, so stop
    # reading as soon as it has parsed the graphics address and tried to
    # connect to it, then shut it down in the `ensure` block.
    output = +""
    reader, _writer, pid = PTY.spawn(bin/"virt-viewer", "-v", "-c", "test://#{testpath}/node.xml",
                                     "--domain-name", "brewtest")
    pids << pid
    Timeout.timeout(60) do
      while (line = reader.gets)
        output << line
        break if output.include?("has a vnc display") &&
                 output.include?("Opening direct TCP connection to display at 127.0.0.1:5910")
      end
    end

    assert_match "Guest brewtest has a vnc display", output
    assert_match "Opening direct TCP connection to display at 127.0.0.1:5910", output
  ensure
    pids&.reverse_each do |process_id|
      Process.kill("TERM", process_id)
      Process.wait(process_id)
    rescue Errno::ESRCH, Errno::ECHILD
      nil
    end
  end
end
