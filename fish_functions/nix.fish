# DESCRIPTION: Run nix with the gh GitHub token so flake ref resolution gets 5000 requests/h instead of 60/h

set -l _token (gh auth token 2>/dev/null)
if test -z "$_token"
  command nix $argv
  return
end

# Function-scope the value: `set -l` inside an if-block would die with the block.
set -l _cfg "access-tokens = github.com=$_token"
if set -q NIX_CONFIG
  if string match -q -- '*access-tokens*' "$NIX_CONFIG"
    set _cfg "$NIX_CONFIG"
  else
    set _cfg (string join \n -- "$NIX_CONFIG" "$_cfg" | string collect)
  end
end
set -lx NIX_CONFIG "$_cfg"
command nix $argv
