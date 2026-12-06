# Qualcomm AI Runtime 2.52 runtime/tool bundle for SA8775P / IQ-9075.
#
# This intentionally installs only the native host runtime/tools and the v73
# DSP deployment libraries (roughly 650 MiB), rather than the 14 GiB SDK.
# Source is a Qualcomm Software Center download and cannot be fetched
# non-interactively. Add the approved archive to the Nix store first:
#   nix-store --add-fixed sha256 ~/Downloads/v2.52.0.261104.zip
{
  lib,
  stdenv,
  requireFile,
  autoPatchelfHook,
  makeWrapper,
  unzip,
  libcxx,
  llvmPackages,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "qairt-sdk";
  version = "2.52.0.261104";

  src = requireFile {
    name = "v2.52.0.261104.zip";
    sha256 = "sha256-5MiEFu+kfrjtMv4r02/mPfWKP0tIo0feXPVlqMOOCWE=";
    message = ''
      Download Qualcomm AI Runtime ${finalAttrs.version} from Qualcomm Software
      Center, verify it is the approved archive, then add it to the local store:
        nix-store --add-fixed sha256 ~/Downloads/v2.52.0.261104.zip
    '';
  };

  nativeBuildInputs = [
    unzip
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [
    stdenv.cc.cc.lib
    libcxx
    llvmPackages.libunwind
  ];

  # FastRPC is supplied by the device image rather than nixpkgs.
  autoPatchelfIgnoreMissingDeps = [
    "libcdsprpc.so"
    # Qualcomm ships one optional Python 3.10 quantizer extension; the host
    # converter is not needed for the precompiled Genie runtime package.
    "libpython3.10.so.1.0"
    "libpython3.12.so.1.0"
    "libLLVM-14.so.1"
    "libtorch.so"
    "libc10.so"
    "libtorch_cpu.so"
  ];
  sourceRoot = ".";

  unpackPhase = ''
    unzip "$src"
  '';

  installPhase = ''
    sdk=qairt/${finalAttrs.version}
    host_dir=${
      if stdenv.hostPlatform.isAarch64 then "aarch64-oe-linux-gcc11.2" else "x86_64-linux-clang"
    }
    mkdir -p "$out/bin" "$out/lib" "$out/include" "$out/share"
    cp -a "$sdk/bin/$host_dir" "$out/bin/$host_dir"
    for f in "$out/bin/$host_dir"/*; do
      ln -s "$f" "$out/bin/$(basename "$f")"
    done
    cp -a "$sdk/lib/$host_dir" "$out/lib/$host_dir"
    cp -a "$sdk/lib/python" "$out/lib/python"
    cp -a "$sdk/lib/hexagon-v73" "$out/lib/hexagon-v73"
    cp -a "$sdk/include/." "$out/include/"
    cp -a "$sdk/share/." "$out/share/"
    cp "$sdk/sdk.yaml" "$out/"
  '';

  postInstall = ''
    host_dir=${
      if stdenv.hostPlatform.isAarch64 then "aarch64-oe-linux-gcc11.2" else "x86_64-linux-clang"
    }
    # Leave qnn-onnx-converter as Python source for the runtime wrapper,
    # which supplies the interpreter and its Python package environment.
    for name in qairt-converter qnn-pytorch-converter qnn-tensorflow-converter qnn-tflite-converter; do
      [ -e "$out/bin/$host_dir/$name" ] || continue
      wrapProgram "$out/bin/$host_dir/$name" --prefix PYTHONPATH : "$out/lib/python"
    done
  '';

  # DSP ELFs are QDSP6, not host aarch64. Do not let autoPatchelf inspect them.
  preFixup = ''
    mkdir -p "$out/.dsp-hide"
    for d in "$out"/lib/hexagon-*; do
      [ -e "$d" ] || continue
      mv "$d" "$out/.dsp-hide/"
    done
  '';
  postFixup = ''
    for d in "$out"/.dsp-hide/*; do
      [ -e "$d" ] || continue
      mv "$d" "$out/lib/"
    done
    rmdir "$out/.dsp-hide"
  '';

  meta = {
    description = "Qualcomm AI Runtime SDK with Genie and QNN tools, including Hexagon v73 support";
    homepage = "https://www.qualcomm.com/developer/software/qualcomm-ai-engine-direct-sdk";
    license = lib.licenses.unfree;
    platforms = lib.platforms.linux;
  };
})
