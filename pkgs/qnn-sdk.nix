# QNN host runtime/tools from Ubuntu's qcom-ppa, pinned to the same QAIRT
# release as qairt-dsp-binaries.nix.  Keep the v73 stub and DSP skeleton in
# lockstep; mixing releases fails during FastRPC session open.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  dpkg,
  systemd,
  qcomVendorLibs,
}:

let
  version = "2.49.0";
  packageVersion = "${version}-0ubuntu1~bpo24.04.2";
  ppaBase = "https://ppa.launchpadcontent.net/ubuntu-qcom-iot/qcom-ppa/ubuntu/pool/main/q/qairt-sdk";

  qairtLibs = fetchurl {
    url = "${ppaBase}/qairt-libs_${packageVersion}_arm64.deb";
    hash = "sha256-63NyYIknzmmty0iwBgyjm8+W8r3PSR+EbrbGWUqWA30=";
  };
  qairtTools = fetchurl {
    url = "${ppaBase}/qairt-tools_${packageVersion}_arm64.deb";
    hash = "sha256-+RdAhep4o9fpegsHcD26DT/uFrNbCo7rAGlekSy/p0k=";
  };
  qairtHeaders = fetchurl {
    url = "${ppaBase}/qairt-headers_${packageVersion}_arm64.deb";
    hash = "sha256-EZOzh+bPVnFpOzRFEfTn690wsusITSVafnbCuXRldoY=";
  };
in
stdenv.mkDerivation {
  pname = "qnn-sdk";
  inherit version;
  dontUnpack = true;

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
  ];
  buildInputs = [
    stdenv.cc.cc.lib
    systemd
    qcomVendorLibs
  ];
  autoPatchelfIgnoreMissingDeps = [ "libcdsprpc.so" ];

  installPhase = ''
    mkdir -p "$TMPDIR/qairt-libs" "$TMPDIR/qairt-tools" "$TMPDIR/qairt-headers"
    dpkg-deb -x ${qairtLibs} "$TMPDIR/qairt-libs"
    dpkg-deb -x ${qairtTools} "$TMPDIR/qairt-tools"
    dpkg-deb -x ${qairtHeaders} "$TMPDIR/qairt-headers"

    mkdir -p "$out/bin" "$out/lib" "$out/include" "$out/share/doc"
    cp -a "$TMPDIR/qairt-libs/usr/lib/." "$out/lib/"
    cp -a "$TMPDIR/qairt-tools/usr/bin/." "$out/bin/"
    cp -a "$TMPDIR/qairt-headers/usr/include/." "$out/include/"

    for package in qairt-libs qairt-tools qairt-headers; do
      doc_dir="$TMPDIR/$package/usr/share/doc/$package"
      if [ -d "$doc_dir" ]; then
        cp -a "$doc_dir" "$out/share/doc/"
      fi
    done
  '';

  meta = with lib; {
    description = "Qualcomm AI Runtime 2.49 QNN host runtime and tools, matching the v73 DSP package";
    homepage = "https://www.qualcomm.com/developer/software/qualcomm-ai-engine-direct-sdk";
    license = licenses.unfree;
    platforms = [ "aarch64-linux" ];
  };
}
