# DESCRIPTION: Run nix with the gh GitHub token so flake ref resolution gets 5000 requests/h instead of 60/h

set -l _token (gh auth token 2>/dev/null)
if test -z "$_token"
  command nix $argv
  return
end
command nix --option access-tokens github.com=$_token $argv
