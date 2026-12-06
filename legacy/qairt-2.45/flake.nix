{
  description = "Legacy QAIRT 2.45 ONNX converter (CPython 3.10)";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/50ab793786d9de88ee30ec4e4c24fb4236fc2674";

  outputs =
    { nixpkgs, ... }:
    let
      pkgs = import nixpkgs {
        system = "x86_64-linux";
        config.allowUnfreePredicate = pkg: nixpkgs.lib.getName pkg == "qnn-onnx-converter";
      };
    in
    {
      packages.x86_64-linux = rec {
        qnn-onnx-converter = pkgs.callPackage ./package.nix { };
        default = qnn-onnx-converter;
      };
    };
}
