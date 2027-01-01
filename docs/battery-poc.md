# Battery proof of concept: two 18650 cells and USB-C charging

Status: proposal, 2026-11-24. First bench result, 2026-11-26: a single 18650 cell on the 5V pin powers the board.

This is the bench version of the power design in the sealed-box draft (`docs/hardware.md`, not yet committed). It skips the box, the magnetic port and the waterproof parts. The goal is just to run the logger from its own battery, charge it from a USB-C cable, and learn the real current draw and runtime.

## The short version

- **Two 18650 cells in parallel** (1S2P): one 3.7 V cell with double the capacity. Not series.
- **Charger: Adafruit bq24074 Universal USB/DC/Solar charger** (Adafruit 4755, about A$28 from Core Electronics). It has USB-C on the board and load sharing, and it's the same charger the sealed box uses, so nothing is thrown away.
- **Fastest from Amazon AU (1–3 days):** a USB-C TP4056 board with protection built in instead. It works, but you have to switch the logger off to charge it. See [Parts list](#parts-list).
- **Protection:** a small 1S protection board between the cells and the charger. The bq24074 doesn't cut the battery off when it's flat.
- **Supply:** the charger's OUT goes through an on/off switch straight to the logger's **5V** header pin. No boost converter and no buck converter. The board's own 3.3 V regulator does the rest.
- **Runtime:** roughly 26–60 hours, depending on the cells, against 12–20 h for the 2400 mAh LiPo in the box draft.
- **Battery level:** two 100 kΩ resistors from 5V to GPIO 0, so the firmware can read the battery voltage.

```
 USB-C cable ──► bq24074 charger (USB-C on board)
                   │ BAT                OUT (4.4 V on charge, else battery V)
                   │                     │
          1S protection board          switch
                   │                     │
     ┌─────────────┴────────┐            ├──► logger 5V   (header pin 10)
  18650 #1 ║ 18650 #2   (parallel)       │
     └──────────────────────┘          100k
                                         ├──► GPIO 0 (battery level), 100 nF to GND
                                       100k
                                         │
 all grounds ────────────────────────── GND ──► logger GND (pin 11)

 optional: charger PGOOD ──► GPIO 20 (low = cable attached)
```

## Why parallel, not series

The Waveshare board takes 5 V on USB-C or the header's 5V pin and makes 3.3 V with an ME6217 linear regulator. There's no battery input and no charger on the board.

| | Parallel (1S2P), 3.0–4.2 V | Series (2S), 6.0–8.4 V |
|---|---|---|
| Feeds the 5V pin directly | Yes | No. 8.4 V is over the ME6217's limit, so it needs a buck converter |
| Charges from plain USB-C 5 V | Yes, any single-cell charger | No. Needs a boost or USB-PD at 9 V, plus a 2S balance charger |
| Cell balancing | Not needed: the cells sit at the same voltage | Needed |
| Parts | Charger, protection, switch | Charger, BMS, balancer, buck |

Series only makes sense for loads that want more than 5 V. The logger wants 3.3 V, so parallel is simpler and wastes nothing.

## How the board gets its voltage

Same reasoning as the box draft:

- The bq24074's OUT is about 4.4 V while the cable is in, and the battery voltage (4.2 V down to about 3.0 V) when it isn't. That goes straight to the 5V pin.
- The ME6217 needs only about 0.1–0.2 V above 3.3 V at our current, so the 3.3 V rail is properly regulated down to a battery voltage of about 3.45 V. Below that it follows the battery down, and the ESP32-C6, screen and SD card keep working to about 3.0 V.
- A "5 V power bank" style module (charger plus boost to 5 V, such as IP5306 boards) would boost 3.7 V to 5 V only for the regulator to throw it away again. That wastes 25–35 % of the battery, and many of those modules switch off at the logger's low current.
- **Load sharing:** with the cable in, the bq24074 powers the logger from the cable and charges the cells separately, so charging still finishes with the logger running.

## Parts list

There are two ways to build it. Prices and delivery dates are what amazon.com.au showed on 2026-11-24 for Sydney (fastest paid delivery; free delivery is about a week). They'll move, and most listings are multi-packs, so there are spares.

- **Fast build, from Amazon in 1–3 days:** a USB-C **TP4056 charger with built-in protection** instead of the bq24074. It's the quickest way to get the logger running on 18650s. Its catch is no load sharing, so **switch the logger off while it charges** (see below).
- **Box-ready build (recommended):** the **Adafruit bq24074**, as designed above, from Core Electronics with next-day delivery. Only the protection board has to come from Amazon. On Amazon AU the charger is an import only (about A$50, 1–2 weeks).

I couldn't find any load-sharing charger on Amazon AU with fast delivery. The Adafruit bq24074 and bq25185 boards and the MCP73871 modules all ship from overseas, or don't ship to Sydney at all.

### Fast build (Amazon AU)

| # | Part | Amazon AU listing | ~A$ | Fastest |
|---|---|---|---|---|
| 1 | Charger + protection | **TP4056 USB-C charging and protection board**, 10-pack: [B0CDKWMXPX](https://www.amazon.com.au/dp/B0CDKWMXPX). 1 A charge, with DW01-style over-charge, over-discharge and short-circuit protection, so no separate protection board. | 17 | overnight |
| 2 | Cells ×2 | **Not from Amazon** (see below). Two identical **Samsung 35E** (3500 mAh, flat top, unprotected) from **Jaycar, cat. SB2630**, in store today. | 30–40 | today |
| 3 | Holders | **Single-cell 18650 holders with wire leads**, AIMALL 8-pack: [B0C1RD2NFL](https://www.amazon.com.au/dp/B0C1RD2NFL). Use two, wired in parallel. | 21 | overnight |
| 4 | Switch | **Mini panel slide switch, SS12F15**, ECSiNG 50-pack: [B0CB5KQVPW](https://www.amazon.com.au/dp/B0CB5KQVPW). Rated 0.5 A; the logger draws under 0.3 A. | 16 | overnight |
| 5 | Battery level | **Resistor kit**, 600 pcs 1/4 W 1 %, 100 Ω–1 MΩ (has 100 kΩ): [B08XYNDHVN](https://www.amazon.com.au/dp/B08XYNDHVN). **100 nF (104) ceramic capacitors**, 100-pack: [B09532ZP1N](https://www.amazon.com.au/dp/B09532ZP1N). | 21 | overnight / Thu |
| 6 | Wire | **22 AWG silicone wire, red/black**, BNTECHGO: [B077XBWX8V](https://www.amazon.com.au/dp/B077XBWX8V). Plus heat-shrink and a multimeter if you don't have them. | 16 | overnight |
| 7 | Meter (recommended) | **USB-C inline power meter**, 4–30 V, 0–6.5 A: [B0CKY57JL9](https://www.amazon.com.au/dp/B0CKY57JL9). For measuring the logger's real current draw. | 20 | Fri |

About A$140–150 with the meter and all the spares, about A$90 without the meter.

### Box-ready build (Core Electronics)

Everything on Core was in stock on 2026-11-24 with next-day delivery to Sydney. Orders before 2 PM ship the same day.

| Part | Core item (SKU) | Qty | ~A$ |
|---|---|---|---|
| Charger | [Adafruit bq24074 USB/DC/Solar charger](https://core-electronics.com.au/adafruit-universal-usb-dc-solar-lithium-ion-polymer-charger-bq24074.html) (ADA4755) | 1 | 28.25 |
| Cells | [18650 cell, 3.7 V 2600 mAh](https://core-electronics.com.au/polymer-lithium-ion-battery-18650-cell-2600mah.html) (CE04624), unprotected, 65 mm. Road freight only. | 2 | 22.90 |
| Holders | [Battery holder, 1×18650, wire leads](https://core-electronics.com.au/battery-holder-1x18650-wire-leads.html) (PRT-12899) | 2 | 5.30 |
| Battery lead | [JST PH 2-pin cable, 200 mm](https://core-electronics.com.au/jst-ph-2-pin-cable-male-header-200mm.html) (ADA3814), plugs into the charger's battery socket | 1 | 1.60 |
| Switch | [SPDT mini power switch](https://core-electronics.com.au/spdt-mini-power-switch.html) (COM-00102) | 1 | 2.95 |
| Resistors | [600-pack 1/4 W 1 % resistors, 30 values](https://core-electronics.com.au/600-pack-of-1-4-watt-1-resistors-30-values-20-of-each.html) (CE05092), for the 100 kΩ pair | 1 | 2.95 |
| Capacitors | [0.1 µF ceramic, 10-pack](https://core-electronics.com.au/0-1uf-ceramic-capacitors-10-pack.html) (ADA753) | 1 | 3.50 |
| Wire (optional) | [Silicone hookup wire kit, 22 AWG](https://core-electronics.com.au/silicone-hookup-wire-kit-6-colours-stranded.html) (CE09603) | 1 | 29.70 |
| Heat-shrink (optional) | [Heatshrink pack, standard](https://core-electronics.com.au/heatshrink-pack-standard.html) (CE09414) | 1 | 15.80 |
| Meter (recommended) | [Adafruit mini OLED USB-C power meter](https://core-electronics.com.au/adafruit-mini-oled-usb-c-power-meter-analyzer.html) (ADA6271) | 1 | 28.05 |
| **Protection** | **Not stocked at Core.** VGOL 1S 3 A protection board 6-pack from Amazon AU: [B0D4YYPV8Z](https://www.amazon.com.au/dp/B0D4YYPV8Z) (overnight) | 1 | 14.59 |

About A$82 for the essentials including the protection board, or about A$155 with the wire, heat-shrink and meter.

- Core's protected 18650 (CE10144) would make the protection board unnecessary, but it was on back-order, and at 70 mm long it doesn't fit standard holders.
- For more runtime, use two Samsung 35E cells (3500 mAh) from Jaycar (SB2630) instead of Core's 2600 mAh cells.

These are search results, not tested parts: cheap modules in particular vary between sellers. Read each listing before you buy, and check every module with the multimeter before it touches a cell.

**Why the cells aren't from Amazon.** Amazon AU doesn't seem to sell loose, name-brand 18650 cells: searches for Samsung, LG, Molicel, XTAR and Nitecore cells turn up chargers, packs with leads already soldered on, or NiMH cells mislabelled as 18650s. Fake and relabelled 18650s are common, so buy cells from a shop that sells them as the real thing. Jaycar's SB2630 is a genuine Samsung 35E. Buy both at the same time so they're from the same batch.

> **Most "2 × 18650" holders are wired in series.** Amazon's "2 slot" 18650 holders, the SparkFun one Core sells (PRT-12900) and most cheap double holders join the cells end to end and give 7.4 V. Don't use one unless you've confirmed it's parallel. Two single holders wired + to + and − to − is the safe choice. Check before you connect anything: with both cells in, a parallel pack reads about 3.6–4.2 V across the leads, a series pack about 7–8.4 V.

### The TP4056's catch: switch off to charge

The TP4056 has **no load sharing**. It decides the battery is full when its current drops to about 100 mA, but it can't tell the logger's 100–170 mA from charge current. With the logger running, the current never drops that low, so it never finishes and holds the cells at 4.2 V. That's hard on the cells if it's left that way.

So with the fast build: **switch the logger off, then plug in USB-C to charge.** The red LED means charging, and green means full. (With it on, the logger shows a charge itself: [Charging display](#charging-display).) It also means no syncing while charging, which the bq24074 version will fix.

### Fast build wiring

The same as the wiring table below, except:

| From | To | Notes |
|---|---|---|
| Both cells' + (joined) | TP4056 **B+** | Parallel, + to +. |
| Both cells' − (joined) | TP4056 **B−** | − to −. |
| TP4056 **OUT+** | Switch → logger **5V** (header pin 10) | OUT is after the protection, so a short or a flat pack cuts the logger off. **Never take the load from B+/B−.** |
| TP4056 **OUT−** | Logger **GND** (header pin 11) | OUT− isn't the same as B− (the protection switch sits between them), so take the logger's ground from OUT−. |
| USB-C on the TP4056 | Charging only | |

No PGOOD wire: the TP4056 doesn't have one. The battery divider on GPIO 0 works the same. Its reading tops out at about 4.2 V while charging, but the logger is off then anyway.

## Wiring (bq24074 build)

| From | To | Notes |
|---|---|---|
| Cell holder 1 + and holder 2 + | Joined together → protection board **B+** | Parallel: + to +. |
| Cell holder 1 − and holder 2 − | Joined together → protection board **B−** | − to −. |
| Protection board **P+ / P−** | JST pigtail → bq24074 **battery socket** | **Check the JST polarity with a multimeter** before plugging in: the bq24074 has no reverse-battery protection. |
| bq24074 **OUT** | Switch → logger **5V** (header pin 10) | The switch breaks this wire. Off = logger off, cells still charge. |
| bq24074 **GND** | Logger **GND** (header pin 11) | |
| Logger 5V (logger side of the switch) → 100 kΩ → **GPIO 0** → 100 kΩ → GND, plus 100 nF from GPIO 0 to GND | | Halves the voltage: 4.4 V on charge reads 2.2 V, well inside the ADC's range. Draws about 20 µA, and nothing when switched off. GPIO 0 is on header U2 and is an ADC1 pin. |
| Optional: bq24074 **PGOOD** | **GPIO 20** | Open drain, low while a cable is attached. Not needed for the bench test and not used by the firmware: charging is worked out from the battery's voltage. The ESP32's internal pull-up is enough. |
| GPS power | **3V3** → transistor switch → GPS VCC | So the GPS gets regulated 3.3 V, not the raw battery voltage, and the firmware can turn it off. See [GPS power switch](#gps-power-switch). (The Keyestudio module takes 3.3–5 V.) |

Leave the charger's charge current at its **1.0 A** default to start. 1 A into two cells is 0.5 A each, which is gentle. You can bridge the 1.5 A jumper later for faster charging (about 0.75 A per cell, still fine for these cells).

> **Switch the logger off before plugging a USB-C cable into the board itself to flash it.** Otherwise the PC's 5 V and the charger's OUT are joined on the 5V pin. Charging through the charger's USB-C port is always fine.

## GPS power switch

Added 2026-12-01; changed to a through-hole transistor on 2026-12-02. The first run-down showed the GPS (about 40 mA) kept draining the cells after the logger's low-battery shutdown, because nothing could turn it off. A PNP transistor on the GPS's supply lets the firmware cut it. It's also what makes the [soft power-off](#soft-power-off) possible: without it the GPS alone would draw 40 mA with the logger "off".

**Why a BC327:** Jason wants through-hole parts only (2026-12-02). A logic-level P-channel MOSFET would be slightly better (no drive current, about 4 mV lost), but the through-hole P-channel MOSFETs sold locally (Jaycar ZT2464 and ZT2467, Core's FQP27P06) are specified at 10 V gate drive and may not turn on from 3.3 V, and the one through-hole logic-level part (NDP6020P) is retired. The BC327 costs about 2.5 mA of base current while the GPS is on (6 % on top of 40 mA) and about 0.1 V, so the GPS gets about 3.2 V. The module is rated 3.3–5 V, so it has its own regulator, and the NEO-7M runs down to 2.7 V. The BC546B on hand is NPN, which could only switch the GPS's ground, and a GPS with its ground switched can find another one through its data pins.

**Circuit (high-side switch):**

```
3V3 ───────────┬──────────── E  BC327 (PNP)
               │               │
              10k          B ──┤
               │           │   │
GPIO 23 ── 1k ─┴───────────┘   C ──── GPS VCC
GND ───────────────────────────────── GPS GND
```

| From | To | Notes |
|---|---|---|
| 3V3 | BC327 **E** (emitter) | |
| BC327 **C** (collector) | GPS **VCC** | Replaces the wire from 3V3 to GPS VCC. |
| **GPIO 23** (header IO23) | 1 kΩ → BC327 **B** (base) | Low: about 2.5 mA of base current, enough to saturate it at the GPS's peak current. GPIO 23 was the last spare header pin; GPIO 20 is kept for PGOOD. It isn't a strapping pin. |
| 10 kΩ | Between **B** and **E** (base to 3V3) | Holds the GPS **off** whenever the pin isn't driven: at reset, during boot, in deep sleep, and if the firmware hangs before starting the GPS. |
| GPS GND | Logger GND | Unchanged. |

BC327 pins: flat face towards you, legs down, they're **C, B, E** from left to right. The firmware drives GPIO 23 **low** to power the GPS, and lets it go (input, so the 10k pulls the base up to the emitter) to turn it off.

**Parts:** a BC327 ([Jaycar ZT2110](https://www.jaycar.com.au/bc327-pnp-transistor/p/ZT2110); a BC328, ZT2112, works the same), a 1 kΩ and a 10 kΩ resistor.

**Back-powering:** with the GPS off, the ESP's TX line (GPIO 18) idles high and would feed the GPS through its RX pin's protection diode, half-powering it. The firmware sets both UART pins to plain inputs whenever the GPS is off. The GPS's TX goes low when it's unpowered, which does no harm to GPIO 19.

**Slower fix after a power cut:** cutting the GPS's power loses its satellite data unless its backup battery (the coin cell or supercap on most NEO modules) keeps the module's memory. With it, a fix comes back in a few seconds (hot start); without it, expect 30 s or more (cold start). Every switch-off (soft or hard) cuts it the same way.

**Check on the bench:** when the GPS powers up, its capacitors draw a short burst of current from the 3V3 rail. If the logger ever resets at that moment, change the 1 kΩ base resistor to 2.2 kΩ: the transistor then limits the burst more, and still switches the GPS's 40 mA fully on.

## Soft power-off

Added 2026-12-01. Jason wants the logger **always connected to its battery**, with a soft power-off that draws **under 5 mA**, so the protected pack can stay plugged in for many days. This replaces the 2026-11-25 "hard switch only" decision. A **power button on GPIO 3** turns it on and off (Jason's choice, 2026-12-01).

**Off** is the ESP32-C6 in deep sleep, the GPS cut by its transistor switch, the screen in sleep mode with the backlight off, and Bluetooth stopped. Waking is a full restart.

| Load when off | Estimate | Notes |
|---|---|---|
| ESP32-C6 deep sleep, power button's pull-up on | about 10 µA | GPIO 3 is an LP pin, so its pull-up stays on and it can wake the chip |
| ME6217 3.3 V regulator, quiescent | about 50 µA | On the board; always on while the battery is connected |
| ST7789 panel in sleep mode | about 10–50 µA | Backlight pin held low through the sleep |
| SD card, idle (deselected) | about 0.1–1.5 mA | Varies a lot by card; the biggest unknown. Chip select is held high so it stays deselected |
| RGB LED on the board (dark) | about 0.5–1 mA | Addressable LEDs draw this even when off; it's on the board's 3V3 |
| Battery-level divider (100k + 100k) | about 20 µA | |
| GPS through the transistor switch | under 1 µA | 40 mA without the switch |
| Charger and protection board | about 5–10 µA | |
| **Total** | **about 0.5–2.5 mA** | **Under the 5 mA target, to be measured** |

At 2.5 mA a 5200 mAh pack lasts about 3 months switched off; at 1 mA, about 7 months. If the measurement comes out high, the SD card is the first suspect (try another card).

**Behaviour:**

- **Off:** hold the power button, or the board's BOOT button, 3 s. "Switching off" shows, the logger writes a `power_off` event, cuts the GPS, sleeps the screen and goes into deep sleep. It waits for the button to be released first, so the release doesn't turn it straight back on.
- **On:** press and hold about 1 s. The chip wakes on any press but goes back to sleep unless the button is still down after 1 s, so a knock in a bag doesn't turn it on. A `power_on` event follows the `boot` event.
- **A button stuck down** (squashed in a bag): the logger sleeps on a one-minute timer and checks again, instead of waking over and over.
- **Short press while on:** the details page, like BOOT (which will be inside the box).
- **Plugging in the battery** turns it on, as before. So does the board's RESET button. BOOT can't: GPIO 9 isn't an LP pin.
- **Auto-off:** on battery, with no movement, no button and no phone for 2 hours (`AUTO_OFF_MS`), it switches itself off, after a one-minute countdown on screen that any button cancels. It's not active on USB or the charger. Anchored for more than 2 hours without a catch, press the power button when the countdown shows (or raise `AUTO_OFF_MS`).
- **Low battery:** the safe shutdown (`BATT_SHUTDOWN_MV`, 3300) uses the same off state. Turned on with a flat battery, it shows "Battery flat" for 3 s and sleeps again.
- **Charging:** with the TP4056 build, the logger no longer needs switching off with a hard switch to charge: off, it draws far less than the charger's 100 mA "full" threshold, so the charge finishes normally.

**Keep a hard switch?** Recommended: a small switch inside the box, in the battery wire, for storage and as a reset if the firmware ever hangs. Nothing else can restart a hung logger in a sealed box. Day to day, it stays on.

**Wiring:** a momentary push button between **GPIO 3** (header IO3, U2 pin 16) and **GND**. No resistor: the internal pull-up is used, and kept on through deep sleep. For the box, a waterproof panel-mount momentary button (IP67, normally open).

## Safety

18650s hold a lot of energy and a short circuit can deliver well over 20 A. These rules matter more than anything else here:

1. **Match the cells before joining them.** Same model, same age, and charge both to within about 0.05 V of each other before they go in parallel (measure each one). Two cells at different voltages dump current into each other the moment they're connected.
2. **Check polarity on every cell, every time.** One cell in backwards in a parallel pair is a dead short between the two cells, and the protection board can't see it because it's outside the cells. Mark + on the holders.
3. **Always have protection in the circuit.** The protection board (or protected cells) cuts off a short, an overcharge, or a flat pack. The firmware stopping at 3.3 V is a second line, not a replacement.
4. **Insulate everything before the cells go in.** Heat-shrink every joint and the protection board. Don't leave bare 18650s rattling in a bag, and check the cell wrappers for nicks: the whole can is negative.
5. **Charge where you can see it**, on a non-flammable surface, at room temperature (Li-ion shouldn't charge below 0 °C or above about 45 °C). The charger's temperature input is off on this board, so it won't stop a hot charge for you. Never charge it in the sun on the boat.
6. **Retire a cell** that gets hot during normal use, has a damaged wrapper, or won't hold a charge. Recycle old cells at a B-cycle drop-off point (many Bunnings, Aldi and Officeworks stores); don't bin them.

## Current draw and runtime

The estimates from the box draft, until we measure:

| Part | Estimate |
|---|---|
| ESP32-C6 at 80 MHz, Bluetooth on | 40–80 mA |
| Screen backlight, bright | 20–40 mA (the firmware dims the screen after 30 s, or turns it off) |
| GPS (NEO-7M) | about 40 mA |
| SD writes | short bursts, small on average |
| **Total** | **about 100–170 mA** |

Using about 85 % of the pack:

| Pack | At 100 mA | At 170 mA |
|---|---|---|
| 2 × 2600 mAh = 5200 mAh (Core) | about 44 h | about 26 h |
| 2 × 3000 mAh = 6000 mAh | about 51 h | about 30 h |
| 2 × 3500 mAh = 7000 mAh | about 60 h | about 35 h |

That's several fishing days per charge. Charging a flat 5200–7000 mAh pack takes about 6–8 hours at 1 A, or about 5 hours at 1.5 A.

**To check on the bench:** the bq24074 has a fast-charge safety timer, typically 5 hours when its TMR pin is left unconnected (TI datasheet, 4–6 h), unless the Adafruit board wires it differently. A 5200 mAh pack takes 5–6 hours at 1 A, so it may stop a little short of full, and a 4-cell pack certainly would. If the CHG LED goes out but the cells read well under 4.15 V, unplug and replug the cable to restart charging, or move to the 1.5 A jumper.

## Target: a week per charge

The goal (2026-11-25) is 8 days between charges, using the logger about 6 hours a day (4–5 hours fishing plus an hour here and there), and off or in a low-power state the rest of the time.

**Active use:** 8 days × 6 h = **48 hours**.

| Logging current | Needed for 48 h | With 85 % usable | Cells (3500 mAh) | Cells (2600 mAh) |
|---|---|---|---|---|
| 170 mA (today's high estimate) | 8160 mAh | 9600 mAh | 3 | 4 |
| 100 mA (today's low estimate) | 4800 mAh | 5650 mAh | 2 | 3 |
| 60 mA (after the firmware work below) | 2880 mAh | 3400 mAh | 1 | 2 |

**The other 18 hours a day** (144 hours over the week):

| Low-power state | Draw | Over 8 days |
|---|---|---|
| Hard off with the power switch | a few µA (protection board only) | nothing worth counting |
| Soft off: chip in deep sleep, GPS and backlight powered down | about 0.2–1 mA | 30–150 mAh |
| "Standby" with the GPS left running | about 40 mA | about 5800 mAh, more than the whole active budget |

So whatever the low-power state is, **the GPS has to be powered down in it**.

**Recommendation:** 4 × 3500 mAh cells in parallel (14 000 mAh, about 11 900 mAh usable). That covers the week even at today's worst-case estimate, with about 45 % to spare, and gives about two weeks once the firmware work is done. Friday's current measurement decides whether 3 cells are enough.

What a 4-cell pack costs:

- **Charging time:** about 14 h at 1 A, or about 10 h with the bq24074 on its 1.5 A jumper. Watch for the bq24074's safety timer ending a charge early (see above).
- **Size and weight:** four 18650s are about 37 × 37 × 65 mm as a 2 × 2 block and about 190 g. The sealed box in `docs/hardware.md` was planned around a flat 2400 mAh LiPo, so it needs a slightly bigger box, and the float check needs redoing.

### Firmware work for efficiency

In order of likely payoff, to be confirmed with the power meter:

1. **Backlight off, not dimmed**, after 30 s, and on again with any button press. Built 2026-12-29, with the panel asleep too (`src/screen_power.h`). It should save about 15 mA of the 50; not measured yet.
2. **GPS power saving.** The NEO-7M draws about 40 mA tracking continuously. u-blox's power save mode, or fewer fixes while the boat is stationary (the logger only writes a point a minute then), could roughly halve that.
3. **Let the CPU sleep** between GPS sentences (ESP-IDF automatic light sleep) instead of spinning at 80 MHz. Needs care so no GPS bytes are lost on the UART.
4. **Bluetooth:** it's already off in Logging mode and only starts in Transfer. Shut the radio down fully when leaving Transfer, too.
5. **Low-power state: decided 2026-11-25, a hard power switch.** Off means the switch is off, with no soft-off or sleep state. The cost is a GPS fix to wait for each time it's switched on. **Changed 2026-12-01:** always connected, with a [soft power-off](#soft-power-off) on a power button (under 5 mA off), made possible by a transistor switch on the GPS's supply ([GPS power switch](#gps-power-switch)). A hard switch stays inside the box for storage and as a reset.

## Battery gauge

The battery card at the bottom of the logger screen shows a bar, the
percentage and the time left. How long the logger has run on this pack (h:mm)
is on the details page (`src/battery_gauge.cpp`).

- **Percentage** comes from the voltage, using the discharge curve from the
  2026-11-30 run to empty (32.7 h at about 50 mA, screen dim), with 0% at
  3.30 V. The shape of a Li-ion curve hardly changes with capacity, so the
  percentage stays right when the pack is swapped.
- **Same load only.** The voltage depends on the load as well as the charge: a
  bright screen (about 135 mA) pulls it down, and it bounces back when the
  screen dims or the logger is switched off. Until 2026-12-03 every reading
  counted, so after each dim spell or switch-off the percentage crept back up,
  and the time left with it (it looked as if sleeping used much less power).
  Now the gauge only learns from readings taken once the screen has been dim or
  off for 30 s (`BATT_SETTLE_MS`), close to the load the curve was measured at. It takes
  the highest reading of each minute, so an SD write or a GPS burst doesn't
  count, and on the same pack the percentage only ever goes down. If the
  screen stays bright for over 10 minutes (`BATT_STEADY_FALLBACK_MS`), the
  bright reading plus the measured sag stands in.
- **Not in Transfer mode.** Bluetooth is extra load too. Until 2026-12-23 the
  gauge kept learning while Transfer mode waited for a phone with the screen
  dim, and because the percentage only goes down, the dip stayed: it looked
  like a big drop at every firmware update. Now it waits until Bluetooth has
  been off for 30 s.
- **Sag:** each time the screen dims or goes off, the logger measures how far the bright
  screen had pulled the voltage down (`status` on the console). A large sag
  means a high-resistance pack: weak cells, a poor connection or thin wires.
- **Time left** is learned on the pack that's fitted: the percentage used per
  hour of running, at the mix of screen on and off the logger is actually used
  with. It shows "--" until it has half an hour and 2% to go on, then "~14 h"
  (rough) until it has 2 hours and 5%, then "14 h". Time switched off isn't
  counted, so a drain while off doesn't skew it.
- **Run time** is the hours run on this pack.
- **New pack:** the first steady reading after switching on decides. More
  than 5 points higher than last seen after USB or a charger was connected, or
  reading 95% or more, is a recharged pack; more than 20 points higher
  otherwise is a pack swapped while off (a resting cell never recovers that
  much). Either way the learning starts again and run time goes back to 0:00.
  A smaller rise is the same pack recovering at rest, and the percentage stays
  where it was.
- The learning is saved in NVS every 10 minutes and at switch-off.
- **Low battery:** at or below 3.45 V (`BATT_WARN_MV`, the knee of the curve,
  about 3 h left at 50 mA) for a minute, the level turns orange and a "Battery
  low" notice shows once, with the time left. It's logged as a `battery_low`
  event. The notice comes back only after the battery has been above 3.6 V.

## Charging display

With one TP4056 board (both cells in parallel on B+/B−, the logger on
OUT+/OUT−) the logger runs from the cells while they charge. It never sees more
than about 4.2 V, so the "USB" reading doesn't apply, and there's no wire from
the charger. `src/charge_detect.cpp` works it out from the voltage alone:

- **Charging:** discharging at one load, the voltage only falls. After a bright
  screen or Transfer mode it climbs back, but not above where it was. So 25 mV
  above the lowest rested reading (screen off and Bluetooth off for over 3
  minutes, last 45 such minutes) for 30 s is a charge.
- **Full:** on charge, at 4.10 V or more, and level for an hour. The charger
  holds the voltage while the current tapers off, so level for a moment isn't
  full. 4.10 V leaves room for loss in the wiring and an uncalibrated divider.
- **Off charge:** 20 mV below the highest reading for 15 s with the screen off
  (more with it bright or in Transfer mode), or level for 30 minutes below 4.10 V.

In the model in `test/test_charge` (7 Ah pack, 1 A), plugging in shows within
about a minute and unplugging mid-charge within about 40 s. **These limits
haven't been checked against a real charge.** The `charge_start`, `charge_full`
and `charge_end` events ([data-format.md](data-format.md)) are there to do that.

What it can't do:

- Switched on when already on charge, there's no step to see. It shows the
  percentage (too high, since the charger holds the voltage up) until the
  voltage has climbed 25 mV: about 15 to 25 minutes at 1 A in the model. If the
  cells are nearly full by then it may never say.
- The same goes for plugging in during the first few minutes after switching on.
- Unplugged when full, the step down is small, so FULL can stay up for an hour
  or more. It means the cells are full, not that the charger is connected.

While it's charging the bar along the top says CHG and the voltage instead of the
percentage, then FULL. The gauge stops, as it does on USB, and starts again 10 minutes after
the charge ends (`BATT_CHARGE_SETTLE_MS`), because the voltage sinks back at
first. Auto-off waits while it's charging; once full, the usual hour starts.

## Firmware hooks

The battery reading is in (`src/battery.cpp`, PR #1). What happens at low battery (`include/config.h`):

```c
#define PIN_BATT_ADC          0      // 100k/100k divider from the 5V pin
#define BATT_LOW_MV           3500   // shown orange
#define BATT_CRITICAL_MV      3350   // shown red
#define BATT_SHUTDOWN_MV      3300   // safe shutdown; 0 = off (see below)
#define BATT_SHUTDOWN_HOLD_MS 60000  // must stay low this long, so a spike doesn't trigger it
#define PIN_GPS_POWER         23     // BC327 base via 1k: LOW = GPS on
```

- **Shutdown:** on battery at or below `BATT_SHUTDOWN_MV` for a minute, the logger does a [soft power-off](#soft-power-off) with the reason `low battery <mV> mV`: GPS off (UART pins as inputs), screen asleep, backlight off, deep sleep. The power button wakes it, and if the battery is still flat it says so and sleeps again.
- **The limit is 3300 mV** (2027-01-01). It was off at first so the app could see whole runs down to brown-out. This switches the logger off in an orderly way, well before the protection board cuts the power at about 2.4 V, which is the backstop. Off, the logger still draws a little, so charge the cells within a few days.
- **Even with the limit off,** the switch helps at brown-out: when the chip resets, GPIO 23 lets go and the pull-up turns the GPS off. It may come back on each time the chip restarts, though, so a brown-out can turn into a reset loop that keeps draining the cells. A shutdown limit avoids that.
- **Power button and auto-off:** see [Soft power-off](#soft-power-off) (`PIN_POWER_BUTTON`, `POWER_OFF_HOLD_MS`, `POWER_ON_HOLD_MS`, `AUTO_OFF_MS`).
- **Console:** `status` shows `GPS power: on/OFF`, and `gps off` / `gps on` switch it by hand, for measuring the GPS's share of the current on the bench.

## Bench results

- **2026-11-26:** a single 18650 cell wired to the board's 5V pin powers the board. This confirms that the ME6217 regulator runs from one cell, with no boost converter. Still to measure: the current draw, the 3V3 rail at low cell voltage, and the runtime.
- **2026-11-30:** current draw on USB through an inline meter (the board's linear regulator passes current straight through, so the battery sees about the same): **about 50 mA** logging with a fix and the screen dimmed to 15 %, **about 135 mA** with the screen bright (90 %). So the backlight costs about 1 mA per percent, and the rest of the board (chip, GPS, card) about 37 mA. At 50 mA the 2-cell bench pack (about 5200 mAh) logs for roughly 85–90 hours, and the 48-hour week needs only about 2800 mAh. Turning the backlight fully off would save about 13 mA more, but it needs a way to wake the screen in the box; left at 15 % for now. Still to measure: searching for a fix and Transfer mode.

## Bench test plan

1. **Measure current first.** Before the battery, put a USB-C power meter between a power bank and the logger. Note the draw logging with a fix and the screen dim, with the screen bright, and in Transfer with the phone syncing.
2. **Build the pack.** Charge both cells to the same voltage, fit them, and check the pack reads 3.6–4.2 V (not 7+ V) at the protection board's output.
3. **Check JST polarity**, then plug the pack into the charger with the switch off. Plug in USB-C: CHG should light.
4. **Switch on.** The logger should boot and run. Measure the 5V pin (about 4.4 V on the cable) and 3V3.
5. **Unplug the cable.** The logger should keep running without a reset, and 5V drops to the battery voltage.
6. **Battery reading.** Once the firmware hook is in, compare `status` with the multimeter.
7. **Run-down test.** Full charge, then leave it logging on the bench until it stops. Note the hours, and check the last log file ends cleanly. This tells us whether the box needs the bigger battery.
