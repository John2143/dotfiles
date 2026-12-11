# lan-hairpin - RouterOS script source (not an /export). Installed as
# /system script "lan-hairpin"; run every minute by the test-script of
# /tool netwatch "lan-hairpin" (device-mode home blocks /system scheduler and
# /tool fetch).
# Purpose: a LAN client that resolves a public name to the WAN address must
# still reach the service. The CR1000B loops UDP back to this router but not
# TCP, so every WAN dst-nat rule is mirrored for in-interface-list=LAN against
# address-list "wan-public".
# Mirrors are derived, never pinned: their to-addresses is copied from the WAN
# rule on every run, so ingress-follow moving the VIP moves them too.
# See argo docs/network-edge.md, section "LAN path to the WAN address".

:local prefix "lan hairpin: "

# 1. Keep address-list wan-public equal to the public IPv4.
:local pub ""
:do { :set pub [:resolve "john2143.com" server=1.1.1.1] } on-error={ :set pub "" }
:if ([:len $pub] = 0) do={
  :log warning "lan-hairpin: could not resolve the public IPv4; leaving wan-public unchanged"
} else={
  :if ([:find $pub "192.168."] = 0 or [:find $pub "10."] = 0 or [:find $pub "127."] = 0) do={
    :log warning ("lan-hairpin: resolved a private address (" . $pub . "); leaving wan-public unchanged")
  } else={
    :local cur [/ip firewall address-list find where list=wan-public]
    :if ([:len $cur] = 0) do={
      /ip firewall address-list add list=wan-public address=$pub comment="WAN IPv4, kept by script lan-hairpin"
      :log warning ("lan-hairpin: wan-public -> " . $pub)
    } else={
      :if ([/ip firewall address-list get ($cur->0) address] != $pub) do={
        /ip firewall address-list set ($cur->0) address=$pub
        :log warning ("lan-hairpin: wan-public -> " . $pub)
      }
    }
  }
}

# 2. Mirror every WAN dst-nat rule into a LAN rule.
:foreach r in=[/ip firewall nat find where chain=dstnat in-interface-list=WAN] do={
  :local c [/ip firewall nat get $r comment]
  :local mc ($prefix . $c)
  :local ta [/ip firewall nat get $r to-addresses]
  :local tp [/ip firewall nat get $r to-ports]
  :local dp [/ip firewall nat get $r dst-port]
  :local pr [/ip firewall nat get $r protocol]
  :local hasTp false
  :if ([:typeof $tp] = "str") do={ :if ([:len $tp] > 0) do={ :set hasTp true } }
  :local m [/ip firewall nat find where comment=$mc]
  :if ([:len $m] = 0) do={
    :if ($hasTp) do={
      /ip firewall nat add chain=dstnat in-interface-list=LAN dst-address-list=wan-public protocol=$pr dst-port=$dp to-addresses=$ta to-ports=$tp comment=$mc
    } else={
      /ip firewall nat add chain=dstnat in-interface-list=LAN dst-address-list=wan-public protocol=$pr dst-port=$dp to-addresses=$ta comment=$mc
    }
    :log warning ("lan-hairpin: added " . $mc)
  } else={
    :if ([/ip firewall nat get ($m->0) to-addresses] != $ta) do={
      /ip firewall nat set ($m->0) to-addresses=$ta
      :log warning ("lan-hairpin: " . $mc . " now -> " . $ta)
    }
  }
}

# 3. Remove mirrors whose WAN rule no longer exists.
:foreach m in=[/ip firewall nat find where chain=dstnat in-interface-list=LAN] do={
  :local c [/ip firewall nat get $m comment]
  :if ([:find $c $prefix] = 0) do={
    :local src [:pick $c [:len $prefix] [:len $c]]
    :if ([:len [/ip firewall nat find where comment=$src]] = 0) do={
      /ip firewall nat remove $m
      :log warning ("lan-hairpin: removed stale mirror for " . $src)
    }
  }
}
