# little-oil-record: saves and uploads the PoE2 currency-exchange order books
# hovered while playing. It looks at the screen only while the game has the
# focus and uses no CPU time otherwise, so it runs for the whole session.
# The region and upload settings are little_oil's own (~/.config/little_oil).
{
  inputs,
  pkgs,
  lib,
  compName,
  ...
}: {
  config = lib.mkIf (compName == "office") {
    systemd.user.services.little-oil-record = {
      Unit = {
        Description = "little_oil: record PoE2 currency-exchange order books";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
      };
      Service = {
        ExecStart = "${inputs.little-oil.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/little_oil market-watch record";
        # It exits while another little_oil is recording; try again later.
        Restart = "on-failure";
        RestartSec = 30;
      };
      Install.WantedBy = ["graphical-session.target"];
    };
  };
}
