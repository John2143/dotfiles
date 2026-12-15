# v6-routed-prefix-guard - RouterOS script source (not an /export). Installed as
# /system script "v6-routed-prefix-guard"; run every minute by the test-script of
# /tool netwatch "v6-routed-prefix-guard" (device-mode home blocks /system scheduler).
# Purpose: the LAN /64 2600:4040:25fc:8df0::/64 is advertised from a static
# /ipv6 nd prefix and works only while the CR1000B routes 8df0::/60 to this
# router's WAN address inside Verizon's 2600:4040:25fc:8d00::/56. If the WAN
# address leaves that /56 (Verizon renumbered), set preferred-lifetime=0s so hosts
# deprecate their 8df0:: addresses at the next RA and fall back to IPv4 (there is
# no NAT66). Restores 1h when the WAN address is back. No WAN global address
# (SLAAC gap) changes nothing. Renumber runbook: argo docs/network-edge.md.
:local lanPrefix 2600:4040:25fc:8df0::/64
:local wanNet "2600:4040:25fc:8d00:"
:local wan ""
:foreach a in=[/ipv6 address find where interface=2GWAN] do={
  :local x [:tostr [/ipv6 address get $a address]]
  :if ([:pick $x 0 4] != "fe80") do={ :set wan $x }
}
:local np [/ipv6 nd prefix find where prefix=$lanPrefix and !dynamic]
:if ([:len $np] != 1) do={
  :log warning ("v6-routed-prefix-guard: expected 1 static nd prefix " . $lanPrefix . ", found " . [:len $np])
} else={
  :if ([:len $wan] > 0) do={
    :local want 1h
    :if ([:find $wan $wanNet] != 0) do={ :set want 0s }
    # get returns a str ("1h"); compare as time or the set (and its log line) repeats every run
    :if ([:totime [/ipv6 nd prefix get ($np->0) preferred-lifetime]] != [:totime $want]) do={
      /ipv6 nd prefix set ($np->0) preferred-lifetime=$want
      :log warning ("v6-routed-prefix-guard: WAN " . $wan . " -> preferred-lifetime " . $want)
    }
  }
}
