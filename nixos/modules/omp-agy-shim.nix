{pkgs}: let
  python = pkgs.python3.withPackages (p: [p.httpx p.certifi]);
in
  pkgs.writeShellScriptBin "omp-agy-litellm" ''
    exec ${python}/bin/python3 ${../scripts/omp_agy_litellm.py} "$@"
  ''
