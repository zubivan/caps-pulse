# caps-pulse

Use the Mac's Caps Lock LED as a status light for coding agents — a poor man's [SidePulse](https://sidepulse.io).

Step 1: a CLI that blinks the LED a few times and stops. It drives the LED directly through IOKit HID, so Caps Lock itself is never toggled, and it restores the LED to the real Caps Lock state afterwards.

## Build & run

```sh
swift build -c release
.build/release/capspulse                 # 5 blinks, 250 ms
.build/release/capspulse -n 10 -i 100    # 10 fast blinks
.build/release/capspulse --list          # which keyboards expose a Caps Lock LED
```

If it fails with "not permitted", give your terminal **Input Monitoring** access in System Settings → Privacy & Security.

## Next

- background daemon with patterns (working / waiting / done)
- Claude Code hooks to switch patterns
