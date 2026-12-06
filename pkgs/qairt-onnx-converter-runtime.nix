{
  lib,
  stdenvNoCC,
  makeWrapper,
  qairtSdk,
  python312,
}:

let
  pythonEnv = python312.withPackages (
    p: with p; [
      numpy
      onnx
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
      rich
      pandas
      setuptools
    ]
  );
  pythonCompat = builtins.toFile "qairt-python-compat-sitecustomize.py" ''
    # QAIRT converter sources still import distutils on Python 3.12.
    import sys
    import setuptools._distutils as _distutils
    sys.modules.setdefault("distutils", _distutils)

    # QAIRT 2.52 reads onnx.version.version, removed in ONNX 1.23.
    # Keep the converter working with the current Nix-pinned ONNX package.
    from types import SimpleNamespace
    import onnx
    if not hasattr(onnx, "version"):
        onnx.version = SimpleNamespace(version=onnx.__version__)
  '';
in
stdenvNoCC.mkDerivation {
  pname = "qairt-onnx-converter-runtime";
  inherit (qairtSdk) version;
  dontUnpack = true;
  nativeBuildInputs = [ makeWrapper ];
  installPhase = ''
    mkdir -p $out/bin $out/lib/python-compat
    cp ${pythonCompat} $out/lib/python-compat/sitecustomize.py
    makeWrapper ${pythonEnv}/bin/python3 $out/bin/qnn-onnx-converter \
      --add-flags ${qairtSdk}/bin/x86_64-linux-clang/qnn-onnx-converter \
      --prefix PYTHONPATH : $out/lib/python-compat \
      --prefix PYTHONPATH : ${qairtSdk}/lib/python \
      --prefix LD_LIBRARY_PATH : ${qairtSdk}/lib/x86_64-linux-clang
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    work=$(mktemp -d)
    (
      cd "$work"
      ${pythonEnv}/bin/python3 - <<'PY'
    import onnx
    from onnx import TensorProto, helper

    inputs = [helper.make_tensor_value_info(name, TensorProto.FLOAT, [1, 4])
              for name in ("x", "y")]
    output = helper.make_tensor_value_info("z", TensorProto.FLOAT, [1, 4])
    graph = helper.make_graph([helper.make_node("Add", ["x", "y"], ["z"])],
                              "smoke_test", inputs, [output])
    model = helper.make_model(graph, ir_version=8,
                              opset_imports=[helper.make_opsetid("", 13)])
    onnx.save(model, "add.onnx")
    PY
      "$out/bin/qnn-onnx-converter" -i add.onnx -o add.cpp
      test -s add.cpp
    )
    runHook postInstallCheck
  '';
  meta = {
    description = "QAIRT 2.52 ONNX converter with pinned Nix Python runtime dependencies";
    platforms = [ "x86_64-linux" ];
    license = lib.licenses.unfree;
    mainProgram = "qnn-onnx-converter";
  };
}
