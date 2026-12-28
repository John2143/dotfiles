# Mirror backlight

The Pi inside the smart mirror drives the panel backlight. `nixos/modules/mirror-backlight.nix` owns the
hardware side and explains the wiring; this page covers the command, the HTTP API and the Home Assistant
light.

## Command, on the mirror

```fish
ssh mirror sudo mirror-brightness 40    # set the level: 1-100, up to two decimals
ssh mirror sudo mirror-brightness off
ssh mirror sudo mirror-brightness on    # back to the last level
```

- 0 is refused, like everything under 1 %: the driver shuts down there and latches off.
- Level and power are separate. Setting a level never switches the panel; while it is off, the level is
  saved for the next `on`.
- The level lives in `/run/mirror-backlight/level`. A boot resets it to `services.mirror-backlight.brightness`
  (40) and turns the panel on. **So does any deploy that changes the store paths in `mirror-backlight.service`,
  which includes every nixpkgs bump.**

## HTTP API

Port 50052 on the mirror, no authentication, open to the LAN. It can only change the backlight.

```fish
curl -s http://mirror.ts.2143.me:50052/brightness
curl -s -X POST -d '{"on": true, "brightness": 40}' http://mirror.ts.2143.me:50052/brightness
```

POST takes `on` (true/false), `brightness` (1-100) or both, and returns the new state. `brightness` is the
saved level even while the panel is off, so `on` is the only field that says whether it is lit.

From `office`, use the tailnet name as above. `office` and the mirror are both on Wi-Fi and cannot reach each
other at LAN addresses. The Home Assistant pod uses `192.168.5.123`, which works from `closet`.

## Home Assistant

`light.mirror_backlight` is a template light over `sensor.mirror_backlight`, which polls the API every 30 s.
Scenes use the light, so keep its entity ID.

- It stayed a light rather than a number plus a switch (2026-12-25), so scenes, groups and voice include it.
  The cost: Home Assistant turns brightness 0 on any light into "turn off" before the template sees it, so
  dragging the slider to 0 switches the panel off.
- After several quick changes the state in Home Assistant can lag by about 10 s. The panel does not. The
  likely cause is Home Assistant spacing out refreshes of the REST sensor.

`/config` is not managed by any repo, so this is the only copy outside the volume. Update it here when it
changes there. In `/config/configuration.yaml`, under the existing `rest_command:`:

```yaml
  mirror_set_backlight:
    url: "http://192.168.5.123:50052/brightness"
    method: POST
    content_type: "application/json"
    payload: '{"on": {{ power | to_json }}{% if pct is defined %}, "brightness": {{ pct | float }}{% endif %}}'
```

and at the top level:

```yaml
rest:
  - resource: "http://192.168.5.123:50052/brightness"
    scan_interval: 30
    timeout: 5
    sensor:
      - name: "Mirror backlight"
        unique_id: mirror_backlight_state
        icon: mdi:mirror
        value_template: "{{ value_json.brightness }}"
        unit_of_measurement: "%"
        json_attributes:
          - "on"

template:
  - light:
      - name: "Mirror backlight"
        unique_id: mirror_backlight_light
        availability: "{{ 'sensor.mirror_backlight' | has_value }}"
        state: "{{ is_state_attr('sensor.mirror_backlight', 'on', true) }}"
        level: "{{ (states('sensor.mirror_backlight') | float(0) * 2.55) | round(0) | int }}"
        turn_on:
          - action: rest_command.mirror_set_backlight
            data:
              power: true
          - action: homeassistant.update_entity
            target:
              entity_id: sensor.mirror_backlight
        turn_off:
          - action: rest_command.mirror_set_backlight
            data:
              power: false
          - action: homeassistant.update_entity
            target:
              entity_id: sensor.mirror_backlight
        set_level:
          - action: rest_command.mirror_set_backlight
            data:
              power: true
              pct: "{{ [(brightness / 255 * 100) | round(1), 1.0] | max }}"
          - action: homeassistant.update_entity
            target:
              entity_id: sensor.mirror_backlight
```

Keep the quotes on `"on"` under `json_attributes`. YAML reads a bare `on` as `true`, the attribute is then
never found, and the light always shows off. A change needs a Home Assistant restart; the light does not
follow the sensor until startup finishes, about a minute.
