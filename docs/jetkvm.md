# JetKVM

The out-of-band KVM in front of `nas`. Two KVM-class devices are on the tailnet:

| Device | Tailnet | LAN | What it is |
|---|---|---|---|
| JetKVM, device name `serverkvm` | `serverkvm-1.ts.2143.me` = **100.64.0.40** | 192.168.5.187 | `jetkvm-v2`, app `0.5.12`, system `0.2.8`, `atx-power` extension; its console is `nas` |
| `glkvm` | 100.64.0.6 | — | separate device, answers with an nginx 301 rather than the JetKVM API |

**Naming trap.** Tailscale holds a stale peer `serverkvm.ts.2143.me` = `100.64.0.4`, offline since
2026-05-04, alongside the live `serverkvm-1` = `100.64.0.40`. `getent hosts serverkvm` resolves to
the dead one and every request fails; use `100.64.0.40` or `serverkvm-1.ts.2143.me`. Neither name
is a host: they are the KVM, and the machine on its screen is `nas`. The device ID is
`fc5fc282683033d2` — `getDeviceID` over either path must return it before you trust the endpoint.

## API

JSON-RPC over `POST /api/rpc` with `Authorization: Bearer <token>`; the token is held by John, not
in this repo. Methods used so far:

```
getDeviceID        getLocalVersion     getVideoState
getATXState        getActiveExtension
```

There is **no method discovery** (`rpc.discover`, `listMethods` → not found), and no HTTP still
route: `/api/video/snapshot`, `/api/device`, `/api/diagnostics` and everything else fall through to
the SPA and return `text/html`. The only non-RPC endpoint that is real is `/metrics` (Prometheus).

| Endpoint | Returns |
|---|---|
| `getDeviceID` | `fc5fc282683033d2` |
| `getLocalVersion` | `{"appVersion":"0.5.12","systemVersion":"0.2.8","sku":"jetkvm-v2"}` |
| `getVideoState` | `ready`, `1920x1200@60`, `source: physical`, `streaming`, `osServices` |
| `getATXState` | `{"power":true,"hdd":true,"responding":true}` |

`osServices.enabled=false` means the host-side guest agent is not running, so there is no clipboard
or USB-gadget passthrough, only the HDMI picture and HID injection.

### Token roles

A token carries a role, and `control` is not enough for anything that reconfigures the device:

- **control** — input, ATX, state reads. `getNetworkState` and `getCloudState` answer
  `-32002 … needs the admin role. The token "…" has the control role.`
- **admin** — network, settings, cloud, token management. Neither an admin token nor admin access
  to the UI is known to be available; most settings work is therefore a UI session job.

## Taking a screenshot

Only WebRTC carries the picture, so the browser tools are the mechanism: open the UI, wait for the
`<video>` element to un-pause, then draw it into a canvas at native resolution.

```js
const tab = await browser.open({ name: "jetkvm", url: "http://192.168.5.187/" });
const res = await tab.evaluate(() => {
  const v = document.querySelector('video');
  const c = document.createElement('canvas');
  c.width = v.videoWidth; c.height = v.videoHeight;
  c.getContext('2d').drawImage(v, 0, 0, c.width, c.height);
  return c.toDataURL('image/png');
});
await write('/tmp/jetkvm-frame.png', Buffer.from(res.split(',')[1], 'base64'));
```

The frame is 1920x1200 and console text sits at the top-left, starting at x≈0. Crop with
`drawImage(v, x, y, w, h, 0, 0, w, h)` at scale 1 — a full-page tab screenshot is ~0.8x too small to
read a terminal.

The UI logs in with the local **password** (`POST /auth/login-local`, cookie session), so a device
token is not a UI login. The omp browser profile already holds a session — reuse it instead of
handling the password.

**Release the device when done.** The UI session holds the "has control" lock, so any other viewer
sees "another session has control". `browser.close({ name: "jetkvm" })` releases it.

## Health signals

`/metrics` is the cheap check: `jetkvm_timesync_status` (1 = synced), `jetkvm_timesync_ntp_total_success_total`,
`jetkvm_cloud_connection_failure_total` (0 when cloud is unused, which is the case here),
`jetkvm_wol_sent_packet_errors_total`, `jetkvm_config_last_reload_successful`. A gap between
`jetkvm_connection_ping_received_total` and `_sent_total` is the browser tab being throttled, not a
device fault.
