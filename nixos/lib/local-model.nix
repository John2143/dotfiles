# Single source of truth for the local Ollama model.
#
# Everything that names a model derives from this file:
#   nixos/modules/frigate-genai-config.nix -> provider.json + the genai image env
#   nixos/modules/omp-config.nix           -> the `tiny` role
# To change the model: set `tag`, set `footprintMib` to the model's measured VRAM
# at 32K context on this card, pull the tag on the host, then push.
{
  tag = "gemma4:12b"; # ollama tag, without the `ollama/` prefix
  footprintMib = 10303; # measured @ 32K context, RX 7900 XTX (ROCm)
  # The gate opens at free VRAM >= footprintMib - gateSlackMib. Near 0 is
  # safest against a load overcommitting while something else holds the card;
  # larger keeps the gate open through desktop growth.
  gateSlackMib = 300;
}
