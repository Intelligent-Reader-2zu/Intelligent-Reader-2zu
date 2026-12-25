# Debug Session: linux-ui-lag
- **Status**: [CLOSED]
- **progress_status**: complete
- **Issue**: The Flutter Linux client feels very laggy when operated in Ubuntu under WSLg. The expected behavior is responsive UI interaction.
- **Project Root**: `D:\smart_note_assistant`
- **Evidence Source**: User-reported platform comparisons, WSLg startup output, and frame timings summarized below; temporary raw logs were cleaned after the session.
- **Debug Server**: Stopped after verification.

## Reproduction Steps
1. Launch the Linux release client in Ubuntu 24.04 on WSL2 through WSLg.
2. On the login screen, click the username or password field and type. The user reports that focus and each character appearing are delayed, although the final text is accurate.
3. Repeat the input interaction and correlate slow-frame timings with the reported delay.
4. Run the same login-field typing check in the Windows Release client. The user reports that Windows has no perceptible delay.
5. Launch the Linux client with `GDK_BACKEND=x11` to use XWayland. The user reports that login input is then responsive.

## Hypotheses & Verification
| ID | Hypothesis | Likelihood | Effort | Evidence |
|----|------------|------------|--------|----------|
| A | The default WSLg Wayland path contributes to the severe input lag; XWayland avoids the user-visible delay. | High | Low | Confirmed by the user's same-screen comparison: Windows Release and Linux launched with `GDK_BACKEND=x11` feel responsive, while default Linux does not. |
| B | Synchronous Flutter UI work or rebuilding blocks each input update. | Medium | Medium | Rejected for the captured slow frames: worst build duration was 0 ms, and login fields have no per-character business callbacks. |
| C | Django/Spring request waits cause the typing delay. | Low | Low | Rejected for the reported typing interaction: requests occur on submit, after the delay being investigated. |
| D | WSL/host CPU or memory contention limits the client. | Medium-Low | Low | Inconclusive: idle CPU and memory are plentiful, but resources were not sampled during the reproduced typing delay. |

## Log Evidence
- Pre-session startup output included `MESA: error: ZINK: failed to choose pdev` and `Using the Impeller rendering backend (OpenGLESSDF)`. This is a lead, not yet proof of the reported interaction lag.
- The client is a Linux release bundle running under WSLg; Django and Spring are hosted on Windows and reachable from WSL through the gateway.
- Chinese glyph boxes were resolved by installing `fonts-noto-cjk`; this session focuses only on perceived interaction latency.
- Debug Server health and event probes succeeded; the initial probe is recorded as line 1 in the NDJSON file.
- Instrumentation was added only in `lib/main.dart` and `lib/auth_api.dart`. Slow-frame events report build/raster/total durations above 24 ms, throttled to one event per second. API events report route, method, status, and elapsed time without request bodies or credentials.
- `flutter analyze --no-pub` passed and all 53 tests passed in the Linux project copy after instrumentation.
- Startup frames are recorded at NDJSON lines 2-3: one frame measured 53 ms total / 49 ms raster; a later batch measured 59 ms total / 25 ms build / 22 ms raster.
- Idle process baseline is recorded at NDJSON line 4: about 302 MiB RSS and 1.9% lifetime-average CPU; WSL reports 32 visible vCPUs, 15 GiB total and 13 GiB available memory. This is not yet a measurement during the reported lag.
- During the user's login-field reproduction, NDJSON line 5 recorded a 42-frame batch with 2 slow frames; the worst was 54 ms total, 0 ms build, and 51 ms raster. This correlates the interaction with raster-stage delay but does not by itself identify whether WSLg, Impeller, or another renderer component is responsible.
- Static inspection of `lib/auth_page.dart` found no per-character API/database work or custom input callback on the username/password fields; authentication requests run only after form submission.
- The user tested the same login-field interaction in the Windows Release client and reported no perceptible lag. This cross-platform comparison supports the Linux rendering/runtime path, rather than shared login UI logic, as the source of the observed difference.
- `glxinfo` and `eglinfo` are not installed in the WSL distribution, so the exact OpenGL/EGL renderer was not queried; no diagnostic packages were installed.
- Launching the Linux bundle with `GDK_BACKEND=x11` opened it through XWayland; the user reported the typing delay was gone. XWayland still logged a DRI3 hardware-acceleration warning.
- X11-mode timing logs still include intermittent slow raster frames (up to 94 ms total / 59 ms raster). The user's input experience improved, but this does not establish that all frame drops are eliminated.
- Removed the temporary frame/API instrumentation from `main.dart` and `auth_api.dart` in both the Windows source and WSL build copy. Linux analyze passed and all 53 tests passed afterward.
- Built a clean Linux Release bundle without debug defines at `/home/user34486/smart_note_assistant/build/linux/x64/release/bundle-x11-clean` and launched it using the same X11 setting. The diagnostic server and temporary evidence directory were removed.

## Verification Conclusion
Windows Release input is smooth. Linux input is delayed under the default WSLg display selection but feels responsive to the user when launched with `GDK_BACKEND=x11`. This is a practical, reversible workaround for manual testing, not a renderer-level fix: X11 logs retain a DRI3 warning and intermittent raster slow frames. The exact WSLg/Wayland/Impeller interaction remains unidentified; host resource contention is inconclusive because resource measurements were taken while idle.

## Final Evidence Gate
- **Evidence Sources**: Recorded user comparisons, WSL startup output, and frame timings summarized above. Temporary raw logs were removed after the session.
- **progress_status**: complete
- **Hypothesis Conclusions**: A=CONFIRMED, B=REJECTED, C=REJECTED, D=INCONCLUSIVE
