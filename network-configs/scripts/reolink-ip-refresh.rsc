# reolink-ip-refresh - RouterOS script source (not an /export). Installed as
# /system script "reolink-ip-refresh"; run every 15 minutes by the test-script
# of /tool netwatch "reolink-ip-refresh" (device-mode home blocks
# /system scheduler).
# Purpose: the camera subnet 192.168.1.0/24 (NVR + cameras) is cut off from the
# internet by the forward rule "block camera subnet WAN egress". The rule
# "reolink auto-update egress" placed just above it accepts TCP 80/443 to
# address-list "reolink-update", which this script rebuilds from the router's
# DNS cache so the NVR can reach Reolink's firmware/update endpoints only.
# The cache, not the :resolve return value, is the source: :resolve returns one
# address, the cache holds every A record, including those of CNAME targets
# (apis/api/cdn.reolink.com -> *.cdn.cloudflare.net). The devices resolve
# through this same cache, so they cannot pick an address missing from the list.
# p2p.reolink.com is deliberately absent: Reolink cloud/P2P stays blocked.
# Accepted trade-off: the Cloudflare addresses are shared edges, so the subnet
# can reach any TCP 80/443 service on them.

/ip firewall address-list remove [find list=reolink-update]
:local hosts {"reolink.com";"www.reolink.com";"apis.reolink.com";"api.reolink.com";"cdn.reolink.com";"home-cdn.reolink.us";"reolink.us"}
:foreach host in=$hosts do={
  :do {
    :resolve $host
    :foreach id in=[/ip dns cache find where name=$host] do={
      :local typ [/ip dns cache get $id type]
      :if ($typ = "A") do={
        :local addr [/ip dns cache get $id data]
        :if ([:len [/ip firewall address-list find where list=reolink-update address=$addr]] = 0) do={
          /ip firewall address-list add list=reolink-update address=$addr comment=$host
        }
      }
      :if ($typ = "CNAME") do={
        :local target [/ip dns cache get $id data]
        :if ([:pick $target ([:len $target] - 1)] = ".") do={
          :set target [:pick $target 0 ([:len $target] - 1)]
        }
        :foreach id2 in=[/ip dns cache find where name=$target] do={
          :if ([/ip dns cache get $id2 type] = "A") do={
            :local addr2 [/ip dns cache get $id2 data]
            :if ([:len [/ip firewall address-list find where list=reolink-update address=$addr2]] = 0) do={
              /ip firewall address-list add list=reolink-update address=$addr2 comment=$host
            }
          }
        }
      }
    }
  } on-error={
    :log warning "reolink-ip-refresh: resolution failed for $host"
  }
}
