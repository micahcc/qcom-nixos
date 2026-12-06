# Host-only QAIRT ONNX converter. Use a Python 3.10 package set: QAIRT's
# converter extensions explicitly link libpython3.10.so.1.0.
{
  lib,
  stdenv,
  fetchurl,
  unzip,
  makeWrapper,
  autoPatchelfHook,
  python310,
  python310Packages,
  llvmPackages,
  llvmPackages_14,
  zlib,
}:
let
  onnxsim = python310Packages.buildPythonPackage rec {
    pname = "onnxsim";
    version = "0.4.36";
    format = "wheel";
    src = fetchurl {
      url = "https://files.pythonhosted.org/packages/d9/6e/80c77b5c6ec079994295e6e685097fa42732a1e7c5a22fe9c5c4ca1aac74/onnxsim-0.4.36-cp310-cp310-manylinux_2_17_x86_64.manylinux2014_x86_64.whl";
      hash = "sha256-zoeDf4l1vuvcyYzAHW0T6EsQkA6ywUA1zhBmw9Zw2W0=";
    };
    nativeBuildInputs = [ autoPatchelfHook ];
    buildInputs = [
      stdenv.cc.cc.lib
      zlib
    ];
    propagatedBuildInputs = with python310Packages; [
      onnx
      onnxruntime
      rich
    ];
    pythonImportsCheck = [ "onnxsim" ];
  };
  py = python310.withPackages (
    p:
    with p;
    [
      numpy
      onnx
      onnxruntime
      pyyaml
      packaging
      protobuf
      scipy
      sympy
      mako
      jinja2
      tqdm
      networkx
      jsonschema
      requests
      pandas
    ]
    ++ [ onnxsim ]
  );
in
stdenv.mkDerivation rec {
  pname = "qnn-onnx-converter";
  version = "2.45.0.260326";
  src = fetchurl {
    url = "https://softwarecenter.qualcomm.com/api/download/software/sdks/Qualcomm_AI_Runtime_Community/All/${version}/v${version}.zip";
    hash = "sha256-/6al1usL4oRt4vpPvrE4nvkaG5LviUzc04ytZu18yrc=";
  };
  nativeBuildInputs = [
    unzip
    makeWrapper
    autoPatchelfHook
  ];
  buildInputs = [
    python310
    llvmPackages.libcxx
    llvmPackages.libunwind
    stdenv.cc.cc.lib
    zlib
    llvmPackages_14.libllvm
  ];
  dontUnpack = true;
  # Full SDK includes libraries for optional converter backends. Do not claim
  # they work until their own dependencies and architectures are tested.
  autoPatchelfIgnoreMissingDeps = [
    "libQnnHtpV73Stub.so"
    "libOpenCL.so"
  ];
  installPhase = ''
    mkdir -p $out/sdk $out/bin $out/compat
    ln -s ${llvmPackages_14.libllvm.lib}/lib/libLLVM-14.so $out/compat/libLLVM-14.so.1
    addAutoPatchelfSearchPath $out/compat
    unzip -q "$src" 'qairt/${version}/bin/x86_64-linux-clang/qnn-onnx-converter' 'qairt/${version}/lib/python/*' 'qairt/${version}/lib/x86_64-linux-clang/*' 'qairt/${version}/include/QNN/*' -d extracted
    cp -a extracted/qairt/${version}/. $out/sdk/
    chmod -R u+w $out/sdk
    # Remove target/aarch64 extensions from host auto-patching.
    find $out/sdk/lib/python -type d -name 'linux-aarch64-oe-gcc11.2' -prune -exec rm -rf {} +
    substituteInPlace $out/sdk/bin/x86_64-linux-clang/qnn-onnx-converter --replace-fail '#!/usr/bin/env python3' '#!${py}/bin/python3'
    makeWrapper $out/sdk/bin/x86_64-linux-clang/qnn-onnx-converter $out/bin/qnn-onnx-converter \
      --set QNN_SDK_ROOT $out/sdk \
      --prefix PYTHONPATH : $out/sdk/lib/python \
      --prefix LD_LIBRARY_PATH : $out/sdk/lib/x86_64-linux-clang
  '';
  meta = {
    description = "Qualcomm QAIRT ONNX to QNN converter (experimental)";
    platforms = [ "x86_64-linux" ];
    license = lib.licenses.unfree;
    mainProgram = "qnn-onnx-converter";
  };
}
