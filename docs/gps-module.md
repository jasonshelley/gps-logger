# The GPS module's switchable features

The GPS is a Keyestudio KS0319, sold as a u-blox NEO-7M. Three of its features can be switched from the app (Settings, Dev) or the console. All three start off, which leaves the module on its factory settings.

| Switch | What it does | u-blox message |
|---|---|---|
| **At sea mode** | Sets the platform model to "at sea", which assumes no vertical movement | `CFG-NAV5` dynModel 5, applying nothing else |
| **SouthPAN corrections** | Looks only for SouthPAN's satellite (PRN 122), with test mode on, corrections on, and ranging and integrity off | `CFG-SBAS` |
| **GPS power save** | Cyclic tracking at a fix a second. It keeps searching when there's no fix | `CFG-PM2`, then `CFG-RXM` |

SouthPAN and power save can't both be on: the receiver can't download corrections in power save. Switching one on switches the other off.

The SouthPAN values are [Geoscience Australia's for u-blox](https://geoscienceaustralia.github.io/SouthPAN-GNSS-Receiver-Documentation/docs/configuration/ublox.html), which start at generation 8. They're untested on this generation 7 chip.

## How it works

`src/gps_config.*` does the talking and `src/ubx.*` the message format. Neither has Arduino code, so `test/test_gps_config` runs them against a pretend GPS.

- The switches are kept in the logger's NVS. The module forgets its settings when its power is cut, so they're set again each time the GPS starts, half a second after its first byte.
- Each setting is read, changed only if it isn't as wanted, and read back. "Ok" means the chip itself reports it. A command with no answer is sent 3 times, 1.2 s apart.
- Switching SouthPAN off sets the receiver to look for any SBAS satellite until its next power cut, which puts the factory settings back.
- When every setting has its answer, the logger writes a `gps_config` event ([data-format.md](data-format.md#events)), so tracks can be compared by setting.

## Checking it

- **App:** the Dev screen shows the chip's answers from the last sync.
- **Console:** `gps` shows the switches, the answers, the chip's version and the fix quality. `gps sea|southpan|save on|off` changes one.
- **Is SouthPAN in use?** The track's `fix_quality` is 2 while corrections are applied, 1 without. The satellite is over the equator, so this needs open sky to the north.
- **Does power save help?** Measure the current with it on and off. The datasheet's figures for the chip alone are 17 mA tracking and 5 mA in power save.
- **No answer** means nothing came back: check the wire from GPIO 18 to the module's RXD.
