# Skyline

A live pixel-art city as your desktop wallpaper.

- The sky follows the real clock: dawn, day, a retro striped sunset, then a night full of stars with the moon coming up
- Three layers of skyline drift at different speeds; window lights flicker on and off through the night
- Neon signs that flicker, blinking antenna lights, traffic with headlights, the odd shooting star
- Every 20–60 seconds a stickman in a red scarf runs and jumps across the rooftops

## The city reacts to your Mac

| What | How it shows | Why |
|---|---|---|
| **Memory** | Smog builds over the skyline as swap fills (none under 1.5 GB, thick by 6.5 GB). Memory pressure forces it in. At night it glows a dirty orange and hides the stars | You see memory trouble before macOS starts pausing apps. Restart the app holding the swap (`memsweep` names it) and the air clears |
| **CPU** | More windows light up, they flicker faster, and traffic speeds up | A busy Mac makes a busy city |
| **Weather** | Rain, snow, thunderstorms with lightning, fog, or overcast skies, from the real weather where you are | |

Changes fade in over a few seconds instead of switching instantly. The menu shows the current readings, for example *Memory: swap 6.3 GB → heavy smog*. Use **React to Memory and CPU** to turn the smog and activity off, and **Weather ▸** to pin a weather.

Live weather uses Location Services, which asks permission once. The location is rounded to 0.1° (about 10 km) and sent to [Open-Meteo](https://open-meteo.com), a free weather service that needs no account, every 15 minutes. That is the only network request Skyline makes.

The art is a small canvas about 230 pixels tall, scaled up with nearest-neighbor filtering so the pixels stay crisp. Each moving part (three skyline layers, clouds, cars, the runner) is its own layer. macOS's compositor slides those layers at the display's refresh rate (60 fps), so scrolling is smooth. The pixels themselves are only redrawn a few times a second, when a layer crosses a whole pixel or a light changes. A layer is only moved when it lands on a different screen pixel.

It uses about **21 MB of memory and 4–5% of one core**. Measuring how much it adds to WindowServer was inconclusive: with other apps open, the difference was within the noise. It caps at 30 fps in Low Power Mode and stops while the screens are asleep or locked. To trade smoothness for battery:

```bash
defaults write com.aarushgupta.skyline fps -int 30    # then quit and reopen Skyline
```

```bash
./build.sh --run            # build into ~/Applications and launch
./build.sh --login --run    # also start it at login
```

The window sits at desktop level: above your real desktop picture, below desktop icons and every app. It covers every screen and every Space. Mission Control and the lock screen still show your normal desktop picture. To make those match, use **Save Snapshot to Desktop** and set that PNG as your picture.

## Menu bar

| Item | What it does |
|---|---|
| Pause / Resume | stop or restart the animation |
| Memory / CPU / Weather lines | what the city is reacting to right now |
| React to Memory and CPU | smog and city activity on or off |
| Weather ▸ | Live Weather (default), or pin Clear / Cloudy / Fog / Rain / Snow / Storm |
| Follow the Clock | the default: real time of day |
| Always Dawn / Day / Dusk / Night | pin one look |
| Time-lapse | a full day in about 3 minutes, for showing off |
| New City | a new random skyline (remembered) |
| Save Snapshot to Desktop | the current frame as a full-resolution PNG |
| Launch at Login | toggle |

## Preview without a window

```bash
~/Applications/Skyline.app/Contents/MacOS/Skyline --render out.png --hour 19.3 [--seed 95] [--size 1440x932] [--seconds 8] \
    [--smog 0.8] [--busy 0.5] [--weather rain] [--intensity 0.7]
```

## Files

| File | |
|---|---|
| `Sources/Scene.swift` | the city: generation, simulation, and the pixel art for each layer and sprite |
| `Sources/SkylineView.swift` | the layer stack, display link, and when to redraw versus just move |
| `Sources/Vitals.swift` | memory and CPU readings, and live weather (location to Open-Meteo) |
| `Sources/Pixels.swift` | pixel buffer, colors, seeded randomness, dithering |
| `Sources/AppDelegate.swift` | desktop-level windows per screen, sleep/lock/occlusion handling, menu |
| `Sources/main.swift` | login flags, `--render`, single-instance guard |

## Screen saver

`./build-saver.sh` builds `Skyline.saver` into `~/Library/Screen Savers` from the same sources: the same city, following the clock, with clear weather (a screen saver can't ask for your location). Then pick **Skyline** in System Settings ▸ Screen Saver. To remove it, delete `~/Library/Screen Savers/Skyline.saver`.

macOS shows the screen saver on the lock screen, so this replaces the default aerial there too.
