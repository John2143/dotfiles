# DESCRIPTION: Run nix with the gh GitHub token so flake ref resolution gets 5000 requests/h instead of 60/h

set -l _token (gh auth token 2>/dev/null)
if test -z "$_token"
  command nix $argv
  return
end
# --option, not NIX_CONFIG: `nix develop` and `nix run` hand their environment to the
# shell or program they start, which would hand them the token too.
command nix --option access-tokens github.com=$_token $argv
