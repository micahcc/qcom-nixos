# Host-side QAIRT model library generator; the model converter is separate.
{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
  makeWrapper,
  python3,
  gnumake,
  clang,
  binutils,
  coreutils,
  gnutar,
}:
stdenvNoCC.mkDerivation rec {
  pname = "qnn-model-lib-generator";
  version = "2.45.0.260326";
  src = fetchurl {
    url = "https://softwarecenter.qualcomm.com/api/download/software/sdks/Qualcomm_AI_Runtime_Community/All/${version}/v${version}.zip";
    hash = "sha256-/6al1usL4oRt4vpPvrE4nvkaG5LviUzc04ytZu18yrc=";
  };
  nativeBuildInputs = [
    unzip
    makeWrapper
  ];
  dontUnpack = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out/sdk $out/bin
    unzip -q "$src" 'qairt/${version}/bin/x86_64-linux-clang/qnn-model-lib-generator' 'qairt/${version}/share/QNN/converter/*' 'qairt/${version}/include/QNN/*' 'qairt/${version}/examples/QNN/converter/models/*' -d unpacked
    cp -a unpacked/qairt/${version}/. $out/sdk/
    chmod -R u+w $out/sdk
    patchShebangs $out/sdk/bin/x86_64-linux-clang/qnn-model-lib-generator
    makeWrapper $out/sdk/bin/x86_64-linux-clang/qnn-model-lib-generator $out/bin/qnn-model-lib-generator \
      --set QNN_SDK_ROOT $out/sdk \
      --prefix PATH : ${
        lib.makeBinPath [
          python3
          gnumake
          clang
          binutils
          coreutils
          gnutar
        ]
      }
    runHook postInstall
  '';
  meta = {
    description = "Qualcomm QAIRT host model library generator (x86_64 target)";
    platforms = [ "x86_64-linux" ];
    license = lib.licenses.unfree;
    mainProgram = "qnn-model-lib-generator";
  };
}
