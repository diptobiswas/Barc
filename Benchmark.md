# Barc against Pi on Apple silicon

## Build 17 · WebRTC and on-demand peer transport · 2026-12-26

[Release verification](Tests/r17-verification.json) · [First order](Tests/r17-first.json) · [Reverse order](Tests/r17-second.json) · [Frame samples](Tests/r17-frames.json)

The optimized app passed 78 Blood tests, seven fork DSP tests, three Go tests and 1,972 checks in 54 separate app runs. Each workload has 16 launch pairs across both orders. The previous two Pi reports remain the frozen external reference. No Pi or Chromium process ran here.

| Median | Build 16 retested | Build 17 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.45 | 5.29 | 13.38 |
| 500 links · page work in ms | 15.55 | 15.19 | 22.62 |
| 24 links · summed process RSS in MiB | 182.66 | 182.72 | 890.08 |
| 500 links · summed process RSS in MiB | 187.75 | 187.05 | 896.16 |
| 24 links · first decoded frame from launch in ms | 155.93 | 157.07 | unavailable |
| 500 links · first decoded frame from launch in ms | 166.49 | 163.49 | unavailable |
| 24 links · launch to page result in ms | 126.53 | 127.92 | unavailable |
| 500 links · launch to page result in ms | 138.06 | 136.41 | unavailable |
| 24 links · launch to window ready in ms | 218.75 | 220.98 | unavailable |
| 500 links · launch to window ready in ms | 227.57 | 226.25 | unavailable |
| Bundle size in MiB | 47.80 | 56.99 | 459.47 |

The smaller page had a 1.14 ms later first frame and a 2.23 ms later ready window. The larger page reached those stages 3 ms and 1.32 ms earlier. The ranges overlap. The signed peer executable adds 9.19 MiB to the app. No peer process runs in these workloads. [Direct renderer trials](Tests/r17-renderer.json) against the prior engine and matching lazy entry scripts measure 24 pairs per fixture. Median page work changed from 5.021 to 5.038 ms and 14.707 to 14.791 ms. Those isolated results provide little evidence of a speed change. All 78 sampled frame comparisons agreed. The 192 updates took a median 18.69 ms using strips and 35.43 ms using full frames. Peer tests used real loopback transport and generated audio, without a microphone, camera, external server or external peer.

## Build 16 · Earlier page startup and Web Audio · 2026-12-26

[Release verification](Tests/r16-verification.json) · [First order](Tests/r16-first.json) · [Reverse order](Tests/r16-second.json) · [Frame samples](Tests/r16-frames.json)

The optimized release passed 78 app tests in Blood, seven DSP tests in the fork and 1,938 assertions across 53 offscreen app groups. Both starting orders used separate disposable profiles, a warm-up and 16 measured launch pairs per workload in total. Each launch fetched the outer page and its frame once and submitted one result. Pi data is historical. No Chromium ran.

| Median | Build 15 retested | Build 16 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.17 | 5.36 | 13.38 |
| 500 links · page work in ms | 15.06 | 15.29 | 22.62 |
| 24 links · summed process RSS in MiB | 183.26 | 182.49 | 890.08 |
| 500 links · summed process RSS in MiB | 187.71 | 186.12 | 896.16 |
| 24 links · first decoded frame from launch in ms | 219.14 | 157.13 | unavailable |
| 500 links · first decoded frame from launch in ms | 218.11 | 163.21 | unavailable |
| 24 links · launch to page result in ms | 164.08 | 127.52 | unavailable |
| 500 links · launch to page result in ms | 172.10 | 137.42 | unavailable |
| 24 links · launch to window ready in ms | 225.36 | 219.18 | unavailable |
| 500 links · launch to window ready in ms | 220.05 | 226.63 | unavailable |
| Bundle size in MiB | 47.62 | 47.80 | 459.47 |

In build 16 the first decoded image arrived 28.3% earlier on the small page and 25.2% earlier on the large page. The timer ends at the page image callback, before screen presentation. Launch to benchmark result fell 22.3% and 20.2%. The separate window-ready signal came 6.18 ms earlier on the small page and 6.58 ms later on the large page. Page work alone increased 3.5% and 1.5%. The [six launch traces](Tests/r16-start.json) come from a separate instrumented build.

The [standalone engine test](Tests/r16-renderer.json) compared forks 22 and 24 in 24 pairs per workload without app preloads. Median page work was 4.588 vs 4.560 ms and 14.176 vs 14.146 ms. The fork loads the graph in the initiating document only on first construction. The release test measured a 500 Hz stereo WAV, checked playback with AVAudioEngine manual rendering and independently decoded joined recording chunks. Both benchmark frames saw AudioContext and MediaRecorder. Codec breadth, device captures, speakers and general site compatibility remain unverified. All 78 image comparisons passed across 192 updates. Changed strips used 18,476 base64 bytes per update at 18.67 ms median. Full frames used 239,972 bytes at 35.43 ms.

## Build 15 · Session recovery and shared windows · 2026-12-26

[Release verification](Tests/r15-verification.json) · [First order](Tests/r15-first.json) · [Reverse order](Tests/r15-second.json) · [Frame samples](Tests/r15-frames.json)

The optimized app passed signature verification, 78 Blood tests and 1,910 assertions across 52 offscreen groups. The popup input test now waits for the returning tab’s view to attach. It passed three separate repeats before the full suite. Both columns use fork 22. There are 16 fresh launch pairs per workload, with warm-ups and both starting orders. No Chromium ran. Pi timing is historical.

| Median | Build 14 retested | Build 15 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.38 | 5.22 | 13.38 |
| 500 links · page work in ms | 15.24 | 15.25 | 22.62 |
| 24 links · summed process RSS in MiB | 182.80 | 183.25 | 890.08 |
| 500 links · summed process RSS in MiB | 187.97 | 187.05 | 896.16 |
| 24 links · first decoded frame from launch in ms | 220.03 | 222.56 | unavailable |
| 500 links · first decoded frame from launch in ms | 218.87 | 219.29 | unavailable |
| Bundle size in MiB | 47.08 | 47.62 | 459.47 |

Light page work was 3.0% lower than the build 14 retest. Heavy page work changed by 0.01 ms. First decoded frames took an extra 2.53 and 0.42 ms. The bundle grew by 0.54 MiB. Across 192 frame updates, all 78 sampled images matched. Median changed-strip delivery took 18.73 ms and 18,476 base64 bytes versus 35.39 ms and 239,972 bytes for full delivery. These workloads start with a new profile. They do not measure startup from a large saved workspace, Handoff latency or website compatibility.

## Build 14 · AppleScript and media in embedded frames · 2026-12-26

[Release verification](Tests/r14-verification.json) · [First order](Tests/r14-first.json) · [Reverse order](Tests/r14-second.json) · [Frame samples](Tests/r14-frames.json)

The same optimized app passed deep signature verification, 75 Blood tests and 1,755 assertions in 46 offscreen runs. Both orders used Blood Browser, with 16 fresh measured launch pairs per workload in total. Build 14 includes the fork fix for late messages from retired subframes. Pi values are frozen historical results. No Chromium ran in this sweep.

| Median | Build 13 retested | Build 14 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.19 | 5.05 | 13.38 |
| 500 links · page work in ms | 15.26 | 15.36 | 22.62 |
| 24 links · summed process RSS in MiB | 183.01 | 183.03 | 890.08 |
| 500 links · summed process RSS in MiB | 187.50 | 187.01 | 896.16 |
| 24 links · first decoded frame from launch in ms | 216.71 | 214.90 | unavailable |
| 500 links · first decoded frame from launch in ms | 218.36 | 218.53 | unavailable |
| Bundle size in MiB | 46.79 | 47.08 | 459.47 |

Page work moved down 2.5% on the light fixture and up 0.6% on the heavy fixture relative to the build 13 retest. The heavy fixture's first decoded frame was within 0.2 ms. The two distributions overlap. The 192 update test matched all 78 sampled images. Sending only changed strips used a median 18,476 base64 bytes and 18.67 ms, against 239,972 bytes and 35.47 ms with full frames. These are loopback navigation and scrolling workloads. They do not establish speed on real sites or functional equivalence.

## Build 13 · Native Easels and live captures · 2026-12-26

[Release verification](Tests/r13-verification.json) · [First order](Tests/r13-first.json) · [Reverse order](Tests/r13-second.json) · [Frame samples](Tests/r13-frames.json)

Build 13 passed 74 Blood tests and 1,613 app assertions in 38 runs. The Easel checks include edit history, file exchange, the board library, and interactive page crops. Each workload used 16 fresh launch pairs in opposite orders with the same Blood Browser renderer. Neither Pi nor Chromium ran for the retest.

| Median | Build 12 retested | Build 13 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.17 | 5.17 | 13.38 |
| 500 links · page work in ms | 14.96 | 14.87 | 22.62 |
| 24 links · summed process RSS in MiB | 182.32 | 182.90 | 890.08 |
| 500 links · summed process RSS in MiB | 187.49 | 187.32 | 896.16 |
| 24 links · first decoded frame from launch in ms | 215.24 | 212.91 | unavailable |
| 500 links · first decoded frame from launch in ms | 213.41 | 212.88 | unavailable |
| Bundle size in MiB | 45.75 | 46.79 | 459.47 |

Page medians moved by less than 1% on each workload. The bundle grew by 1.04 MiB. All 78 image comparisons matched. For 96 small updates, the median time per update was 18.66 ms with strips and 35.42 ms with full frames. This test measures the fixture and says little about remote sites, board complexity or animation smoothness.

## Build 12 · Markdown Notes and variable-font measurements · 2026-12-26

[Release verification](Tests/r12-verification.json) · [First order](Tests/r12-first.json) · [Reverse order](Tests/r12-second.json) · [Frame samples](Tests/r12-frames.json)

Barc 12 passed 70 Blood tests and 1,412 assertions across 34 separate app runs. The 193 Notes checks include two processes, native paste and undo, concurrent windows, import and recovery. A separate failure in Capture reproduced once in four runs before the fix. The rebuilt app checks initial editor focus and focus after saving or cancelling.

Both orders ran on this Mac with 16 measured launches per build per fixture and two warm-ups. The Pi columns retain the first comparison’s figures. Pi did not run again. Only Barc has the comparable first-frame measurement.

| Median | Build 11 retested | Build 12 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.33 | 5.04 | 13.38 |
| 500 links · page work in ms | 17.59 | 14.95 | 22.62 |
| 24 links · summed process RSS in MiB | 181.92 | 182.04 | 890.08 |
| 500 links · summed process RSS in MiB | 186.98 | 186.24 | 896.16 |
| 24 links · first decoded frame from launch in ms | 211.30 | 209.97 | unavailable |
| 500 links · first decoded frame from launch in ms | 212.28 | 216.06 | unavailable |
| Bundle size in MiB | 45.45 | 45.75 | 459.47 |

Page work decreased by 5.3% and 15.0% on the light and heavy pages. Heavy first-frame time increased by 3.78 ms. These local fixtures do not measure browsing speed on arbitrary sites. The 78 frame checks all matched. Sending changed rows took a median 18.65 ms per update and sending entire frames took 35.43 ms.

The [engine comparison](Tests/r12-engine.json) alternated 32 pairs per workload after warm-up. Median 500-link page work fell from 16.69 to 14.35 ms. An earlier attempt to prepare system fonts in advance took 16.32 ms against 16.08 ms in its own run, so it was discarded. The retained change caches per-face text metrics and variable glyph widths. [Forty comparisons](Tests/r12-fonts.json) checked the exact layout of 80 elements and the screenshot bytes before and after resizing text. They include display scales of 1× and 2×, generic and local faces, fallback, vertical type, mixed languages and emoji.

## Build 11 · Capture, markup, portrait and offline quotes · 2026-12-26

[Release verification](Tests/r11-verification.json) · [First order](Tests/r11-first.json) · [Reverse order](Tests/r11-second.json) · [Frame samples](Tests/r11-frames.json)

Builds 10 and 11 ran in two launch orders with eight measured pairs per order and page type after warmups. The Pi columns use the [original results](Tests/results.json) and [repeat](Tests/repeat.json). No Pi process ran during this comparison. Page checksums agreed throughout.

| Median | Build 10 retested | Build 11 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.21 | 5.05 | 13.38 |
| 500 links · page work in ms | 17.60 | 17.70 | 22.62 |
| 24 links · summed process RSS in MiB | 181.94 | 182.16 | 890.08 |
| 500 links · summed process RSS in MiB | 187.01 | 186.62 | 896.16 |
| 24 links · first decoded frame from launch in ms | 209.22 | 210.16 | unavailable |
| 500 links · first decoded frame from launch in ms | 209.13 | 212.53 | unavailable |
| Bundle size in MiB | 44.35 | 45.45 | 459.47 |

The smaller fixture’s median page work fell 3.0%, while the larger fixture rose 0.5%. First decoded frames took 0.94 and 3.40 ms longer respectively. The memory differences were below 0.4 MiB and the app grew 1.10 MiB. All 78 image comparisons agreed across the two transport modes. The 96 updates per mode took medians of 35.48 ms for full frames and 18.69 ms for partial frames. The median base64 sizes per update were 239,972 and 18,476 bytes respectively.

Verification now includes capture at Pi’s pointer coordinates, comparison with 21 output predicates for selection, markup and portrait capture, cropping at display scale, actual clipboard and PNG pixels, scrolling, stale responses, a second portrait process using the original disposable home, and an offline quote document inside a fresh Blood engine. The tests use named pasteboards, synthetic pages and temporary files. The Save dialog destination is injected. No personal wallpaper, message delivery or external sharing service was exercised.

## Build 10 · Visual Boosts and earlier page startup · 2026-12-26

[Release verification](Tests/r10-verification.json) · [First order](Tests/r10-first.json) · [Reverse order](Tests/r10-second.json) · [Frame samples](Tests/r10-frames.json)

The launch path now begins the first page at its predicted viewport size during native window setup. These results cover 16 measured pairs per page with warmups in two orders on the same Mac. All page checksums matched. Pi values come from the [original run](Tests/results.json) and [repeat](Tests/repeat.json), kept frozen to avoid running Chromium. The first frame metric ends when the app decodes its first page image. It excludes display scanout.

| Median | Build 9 retested | Build 10 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.32 | 5.14 | 13.38 |
| 500 links · page work in ms | 17.11 | 17.41 | 22.62 |
| 24 links · summed process RSS in MiB | 181.82 | 181.66 | 890.08 |
| 500 links · summed process RSS in MiB | 185.68 | 186.34 | 896.16 |
| 24 links · first decoded frame from launch in ms | 240.98 | 211.42 | unavailable |
| 500 links · first decoded frame from launch in ms | 247.24 | 211.84 | unavailable |
| Bundle size in MiB | 42.95 | 44.35 | 459.47 |

Median first frame latency fell 12.3% on the smaller page and 14.3% on the larger page. The smaller page did 3.3% less timed work, while the larger page took 1.8% longer. Summed resident memory changed by less than 1 MiB. In a separate comparison of full versus partial frame updates on the new build, 78 checks matched the reference images. The 96 updates per method took a median of 35.42 ms for full frames and 18.66 ms for strips. The respective transport sizes were 239,972 and 18,476 base64 bytes per update.

[Canvas runs](Tests/r10-paint.json) and [reversed order](Tests/r10-paint-reverse.json) use instrumented builds 8 and 10 with 12 measured pairs per size plus warmups. All 56 first frames matched the pixel probes. Median process start to a verified image went from 274.74 to 250.05 ms at 320 × 240 and from 490.41 to 440.71 ms at 720 × 540. The earlier start leaves more window setup after the smaller canvas finishes. The wait after drawing increased from 17.56 to 47.41 ms for the smaller canvas and from 43.56 to 43.76 ms for the larger canvas. Drawing itself went from 51.59 to 52.36 ms and from 244.39 to 246.21 ms.

The renderer comparison checked 1,056 color samples across 22 screenshots. The largest channel error was one level in 255, with unchanged bitmap and canvas samples. Boost checks include 39 page observations drawn from pinned reference inputs. These results cover the fixtures and the sampled pixels only.

## Build 9 · Live Favorites and folder previews · 2026-12-26

[Release verification](Tests/r9-verification.json) · [First order](Tests/r9-first.json) · [Reverse order](Tests/r9-second.json) · [Frame samples](Tests/r9-frames.json)

Both optimized Barc releases ran on this Mac. The first and reversed orders give 16 measured pairs per page type, plus warmups. The Pi reference is the [original run](Tests/results.json) and [repeat](Tests/repeat.json). This round used only Blood.

| Median | Build 8 retested | Build 9 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.33 | 5.30 | 13.38 |
| 500 links · page work in ms | 17.31 | 17.27 | 22.62 |
| 24 links · summed process RSS in MiB | 181.45 | 181.57 | 890.08 |
| 500 links · summed process RSS in MiB | 185.23 | 185.56 | 896.16 |
| 24 links · first decoded frame from launch in ms | 239.43 | 242.93 | unavailable |
| 500 links · first decoded frame from launch in ms | 244.91 | 250.32 | unavailable |
| Bundle size in MiB | 42.05 | 42.95 | 459.47 |

All page checksums agreed. Page work changed by less than 1%, while first image latency increased 1.5% and 2.2% from the corresponding retests. The small RSS increases are under 0.4 MiB per workload. RSS sums can count shared mappings multiple times. The independent frame comparison measured 35.47 ms for full frames and 18.67 ms for strips over 96 updates per mode. All 78 image checks passed.

The new checks exercise window-local Command-click using Pi’s own coordinate and modifier, preservation of unsaved content, five live document probes and actual request counts. Folder filtering also verifies the displayed result with OCR. [Coverage](Parity.md) records the distinctions between these inputs and the upstream suites.

## Build 8 · Startup, popup windows and Reader · 2026-12-26

[Release checks](Tests/r8-verification.json) · [First run](Tests/r8-first.json) · [Reverse order](Tests/r8-second.json) · [Frame samples](Tests/r8-frames.json) · [Launch trace](Tests/r8-start.json)

The same Apple silicon Mac ran 16 measured pairs per page type plus warmups, alternating the order and then reversing it. Only the two local Barc builds ran. The Pi column comes from the [earlier measurements](Tests/results.json) and [repeat](Tests/repeat.json). Each release uses separate temporary homes for every launch.

| Median | Build 7 retested | Build 8 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.54 | 5.50 | 13.38 |
| 500 links · page work in ms | 17.43 | 17.80 | 22.62 |
| 24 links · summed process RSS in MiB | 182.41 | 181.32 | 890.08 |
| 500 links · summed process RSS in MiB | 186.61 | 185.56 | 896.16 |
| 24 links · first decoded frame from launch in ms | 284.88 | 251.74 | unavailable |
| 500 links · first decoded frame from launch in ms | 299.60 | 259.15 | unavailable |
| Bundle size in MiB | 41.59 | 42.05 | 459.47 |

All page checksums agreed. The first image arrived earlier in all 32 measured pairs. Median startup fell 11.6% and 13.5% respectively. The heavier fixture took 2.2% longer to execute in the page, with a median paired ratio of 1.003. RSS fell by about 0.6% on each page. Summing the resident sizes can count shared pages more than once. The separate live frame comparison passed 78 reference checks, with median update times of 18.69 ms for changed strips and 35.44 ms for complete images over 96 updates each.

### First image checks

A timed build put the target request ahead of AppKit layout. It handles queued responses at two points as the window is assembled. The renderer can then start painting on its own page load signal. The trace covers five measured starts at each step on the 24-link fixture. Median time to first request went from 200.53 ms to 129.87 ms, application startup to first navigation from 263.24 ms to 230.09 ms, and startup to first decoded image from 288.29 ms to 270.09 ms. These traces were collected during development. Use the paired release comparison above for performance.

An early implementation could send a blank image before document commit. The measurements from that attempt are excluded. The final renderer waits for commit before it starts a 180 ms streaming deadline. The [initial frame check](Tests/initial_frame.py) verified an image after a 72 ms blocking script, an intermediate and a finished image for a slow script, and the same sequence with a further 270 ms delay for headers. All five matched full screenshots. The deadline keeps an unfinished document from waiting indefinitely for its subresources.

For a separate [canvas benchmark](Tests/r8-paint.json) and [reverse run](Tests/r8-paint-reverse.json), the timer stopped at an image whose pixels passed an independent check. All 56 launches including warmups delivered that image first. There were 12 measured pairs per size. The screen scale was 2×.

| Canvas CSS dimensions | Build 7 median launch | Build 8 median launch | Change | After canvas completion, build 7 → 8 |
| --- | ---: | ---: | ---: | ---: |
| 320 × 240 | 324.30 ms | 270.55 ms | −16.6% | 17.23 → 17.01 ms |
| 720 × 540 | 547.54 ms | 489.89 ms | −10.5% | 42.89 → 42.83 ms |

Most of the improvement came before canvas completion. These are local workloads with controlled answers. Pi has no matching first-frame or canvas result. No conclusion about general web compatibility follows from these timings.

## Build 7 · Tab switching and page tools · 2026-12-26

[Release verification](Tests/r7-verification.json) · [Forward samples](Tests/r7-first.json) · [Reverse samples](Tests/r7-second.json) · [Frame samples](Tests/r7-frames.json)

Both optimized Barc builds ran on the same Mac in alternating order and again in reverse order. Each workload has 16 measured launches per build plus warmups. All local page checksums matched. Pi’s measurements come from the archived runs below. Only Blood ran for this comparison.

| Median | Build 6 retested | Build 7 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.28 | 5.54 | 13.38 |
| 500 links · page work in ms | 17.20 | 17.79 | 22.62 |
| 24 links · summed process RSS in MiB | 227.34 | 182.46 | 890.08 |
| 500 links · summed process RSS in MiB | 231.12 | 187.06 | 896.16 |
| 24 links · first decoded frame from launch in ms | 263.23 | 288.75 | unavailable |
| 500 links · first decoded frame from launch in ms | 276.07 | 302.43 | unavailable |
| Bundle size in MiB | 40.58 | 41.59 | 459.47 |

RSS fell in all 32 pairs. First-frame time regressed by 9.7% on the lighter page and 9.5% on the heavier page. The separate viewport experiment measured 18.72 ms for changed strips and 35.40 ms for full frames across 96 updates per mode. All 78 image comparisons passed.

### Fresh tab frames

[Eight-tab samples](Tests/r7-cache.json) · [Native compositor](Mac/Frames.swift) · [Protocol test](Tests/resume_protocol.py)

The instrumented build kept eight live pages at 1956 × 1552 pixels. It varied AppKit drawing versus direct layer contents, full restart versus resumed strips versus the adaptive policy, and untouched versus edited background documents. Each of the twelve combinations ran once for correctness and six more times for measurement. The 84 independent warm-up screenshots matched their corresponding live frames. All 504 timed returns preserved their input drafts.

| Median | Previous drawing and restart | Direct layer and adaptive resume |
| --- | ---: | ---: |
| Last full-resolution image available to the host | 2.12 ms | 2.13 ms |
| Fresh frame accepted, unchanged | 59.04 ms | 23.63 ms |
| Fresh frame accepted, edited | 58.86 ms | 26.36 ms |
| Summed process RSS, eight tabs | 1,111.75 MiB | 797.73 MiB |
| App process RSS | 562.16 MiB | 248.43 MiB |

Both columns use the same compressed snapshot cache and executable. The previous column switches on the earlier AppKit drawing path and full restart. The app observed fresh frames on the main thread by polling every 2 ms. These are software timings. Physical display refresh and input-to-photon latency are outside the measurement.

After a fresh raster of an unchanged page, Blood confirmed the prior bitmap with zero Base64 payload bytes on all 42 measured adaptive returns. The changed-page tests sent a median of 267,076 bytes. With strips forced that fell to 5,000 bytes, but the Mac took 34.08 ms to show the update. For this reason the host requests a complete PNG for changes on resumption when the most recent full frame was at most 512 KiB of Base64. That threshold is provisional. Continuous updates still use changed rows.


## Build 6 · Settings, shortcuts and question review · 2026-12-26

[Release verification](Tests/r6-verification.json) · [Forward samples](Tests/r6-first.json) · [Reverse samples](Tests/r6-second.json) · [Frame samples](Tests/r6-frames.json)

Barc 5 and 6 ran on the same Mac in alternating order, then repeated with the starting order reversed. Each workload has 16 measured launches per build plus warmups. Pi values use the earlier saved samples. Only Blood ran during this comparison. All DOM checksums matched. Page work ends at the local fixture’s verified result. First frame starts at process launch and ends at a decoded viewport.

| Median | Build 5 retested | Build 6 | Pi Preview 15 historical |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.22 | 5.22 | 13.38 |
| 500 links · page work in ms | 17.31 | 17.22 | 22.62 |
| 24 links · summed process RSS in MiB | 225.96 | 226.81 | 890.08 |
| 500 links · summed process RSS in MiB | 229.96 | 230.49 | 896.16 |
| 24 links · first frame in ms | 259.01 | 266.05 | unavailable |
| 500 links · first frame in ms | 271.69 | 276.22 | unavailable |
| Bundle size in MiB | 37.81 | 40.58 | 459.47 |

Page work stayed within 0.5% of build 5. The median first frame took 2.7% longer on the lighter page and 1.7% longer on the heavier one. Both RSS medians rose by less than 1 MiB. In the separate viewport experiment, changed strips arrived in 18.70 ms versus 35.42 ms for full frames across 96 updates per mode. All 78 reference comparisons passed.

The release passed 579 assertions in 13 isolated homes and 48 Blood unit tests. The global shortcut was never installed. The tests exercised question review with synthetic responses and no live provider calls. Recompute with `python3 Tests/compare_runs.py Tests/r6`.

## Build 5 · Find, canvas, tab lifetime and Command Bar · 2026-12-26

[First run](Tests/r5-first.json) · [Reversed run](Tests/r5-second.json) · [Frame samples](Tests/r5-frames.json) · [Release verification](Tests/r5-verification.json) · [Reproduction](README.md) · [Coverage](Parity.md)

The two release builds ran in alternating order on the same Mac. Pi is a historical reference on this machine. Its binary was excluded from this session. Page work measures the local request through the checked DOM results, before a visible page is guaranteed. The first decoded image can be blank.

| Median of 16 per workload | Barc 4 retested | Barc 5 | Pi Preview 15 previously |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.09 | 5.21 | 13.38 |
| 500 links · page work in ms | 16.56 | 16.98 | 22.62 |
| 24 links · summed process RSS in MiB | 226.72 | 226.49 | 890.08 |
| 500 links · summed process RSS in MiB | 230.44 | 230.93 | 896.16 |
| 24 links · first frame in ms | 252.22 | 254.30 | unavailable |
| 500 links · first frame in ms | 263.33 | 270.58 | unavailable |
| Bundle size in MiB | 37.10 | 37.81 | 459.47 |

Build 5 took 2.4% and 2.5% longer for the DOM work than build 4. Single-page memory was within 0.3%. The separate strip test delivered changes at a median 18.72 ms against 35.34 ms for full images. All 78 images matched. Recalculate with `python3 Tests/compare_runs.py Tests/r5`. The 40 Blood tests and eight app runs with 388 assertions passed. The [verification log](Tests/r5-verification.json) includes the app and engine digests and names each check.

### Rendering and memory

[Canvas redraw samples](Tests/r5-canvas.json) · [Selection samples](Tests/r5-selection.json) · [Large messages](Tests/r5-paint.json) · [Reversed order](Tests/r5-paint-reverse.json) · [Eight tabs](Tests/r5-tabs.json)

These are separate controlled comparisons of Barc against its own earlier implementation. The direct Blood tests took timestamps at the application pipe before decoding the JSON. They checked every control snapshot against the native compositor’s result. Script and render scheduling are included in the elapsed time.

- In six alternating canvas pairs, a static canvas used a median 1.18% of one core, down from 20.11% with a 50 ms fallback. A 96 × 12 rectangle painted with no DOM change reached the pipe in 19.90 ms, down from 55.55 ms over 96 updates per side. All 36 reference pictures matched. These two intermediate renderer builds isolate the introduction of drawing versions. Idle CPU is the difference between two readings of renderer process time divided by elapsed time.
- In four alternating selection pairs, changing only a DOM range reached the pipe in 13.47 ms, down from 998.72 ms over 32 changes per side. Input, textarea and password-field selection and caret updates on the new build took 17.00 ms across 40 changes. All 116 reference pictures matched. The measured renderer includes both changes.

The optimized test app used separate switches for the reader and the tab cache. Both reader configurations ran the same script in the same Blood engine and generated the same pseudorandom pixels. A measurement required every RGBA channel of every pixel at 2× to match an independent generator. The timestamp is from the first successful decoded frame, before checking its bytes. No nonmatching frame preceded it. The app runs offscreen. These times exclude display scanout.

| 12 pairs per size, median in ms | Original reader | Incremental reader |
| --- | ---: | ---: |
| 320 × 240 · canvas work | 51.46 | 51.48 |
| 320 × 240 · ready POST to decoded frame | 73.00 | 17.83 |
| 320 × 240 · launch to decoded frame | 349.83 | 292.68 |
| 720 × 540 · canvas work | 248.08 | 247.99 |
| 720 × 540 · ready POST to decoded frame | 954.55 | 43.19 |
| 720 × 540 · launch to decoded frame | 1,427.71 | 514.33 |

For tab switching, each version kept eight pages live with unique drafts and only the foreground stream running. The test used a 1956 × 1640 device bitmap, one warm-up per method and six timed samples per method, rotating the order. It verified 42 restored drafts per method. The compressed warm-up also compared the seven complete cached images to their decoded originals.

| Median | Full images | Thumbnails only | Thumbnail and lossless cache |
| --- | ---: | ---: | ---: |
| Retained image data in MiB | 98.10 | 16.25 | 17.11 |
| App RSS in MiB | 774.22 | 606.22 | 582.09 |
| Summed RSS in MiB | 1,329.97 | 1,159.50 | 1,135.12 |
| Full resolution available in ms | 0.46 | 56.77 | 2.28 |
| New live frame in ms | 44.45 | 56.77 | 59.21 |

The lossless cache cut retained image data by 82.6% and saved 194.85 MiB in summed RSS on this workload. The fresh redraw regressed by 14.76 ms. The cached image is a prior view and can be stale until that redraw. Barc skips lossless storage above 1 MiB compressed or 12 million source pixels. Photographs and video may revert to thumbnail-only behavior. RSS includes allocator high-water effects and shared mappings. It does not measure private memory. Use `python3 Tests/check_rendering.py Tests/r5` to recalculate the comparisons.

## Build 4 · Peek, links and live frames · 2026-12-26

[First run](Tests/r4-first.json) · [Reversed run](Tests/r4-second.json) · [Frame samples](Tests/r4-frames.json) · [Repeat the tests](README.md) · [Coverage](Parity.md)

Both fresh builds use Barc’s Blood Browser fork. Build 4 adds per-tab Peek, native back and forward recovery, link previews and a single-pass message reader. The historical Pi figures come from a different session. No Pi binary ran during this comparison.

| Median of 16 per workload | Barc 3 retested | Barc 4 | Pi Preview 15 previously |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 5.36 | 5.30 | 13.38 |
| 500 links · page work in ms | 17.27 | 17.45 | 22.62 |
| 24 links · summed process RSS in MiB | 226.82 | 226.62 | 890.08 |
| 500 links · summed process RSS in MiB | 231.18 | 231.16 | 896.16 |
| 24 links · first frame in ms | 270.84 | 268.95 | unavailable |
| 500 links · first frame in ms | 285.27 | 277.89 | unavailable |
| Bundle size in MiB | 36.70 | 37.10 | 459.47 |

First-frame medians moved slightly earlier. The time spent on page work changed by about 1% in either direction. Build 4 was faster on page work in 5 of 16 pairs for each size. The small differences and shared host do not establish a repeatable page-work improvement over build 3. All 78 independent frame comparisons matched, at 18.63 ms per strip update and 35.44 ms for full capture. Run `python3 Tests/compare_runs.py Tests/r4` for ranges and ratios.

In a separate [reader microbenchmark](Tests/PipeTiming.swift), the median time to delimit 239,972 bytes in 8 KiB chunks fell from 12.20 to 0.013 ms in 12 alternating pairs. A 2 MiB message fell from 883.58 to 0.178 ms. Those times exclude rendering, IPC, JSON parsing and image decoding. The helper passed 32 duplex rounds. Release checks included 33 Blood tests, 39 link assertions, 40 Peek assertions and the 203-check integration run. The unsigned fork SHA-256 is `95dd0619cbdd96ae715e6ce99f90660a8c3648e6d9bfe6ebb02e597117a2a752`.

## Build 3 · Renderer startup, media and windows · 2026-12-26

[First run](Tests/r3-first.json) · [Reversed run](Tests/r3-second.json) · [Frame samples](Tests/r3-frames.json) · [Welcome image metrics](Tests/r3-welcome.json) · [Coverage](Parity.md)

Both workloads completed faster in Barc 3 than in the paired Barc 1 run in all 32 pairs. Barc 3’s medians also fell below the historical Pi medians. Only Barc ran in this session. The Pi figures are earlier measurements on the same Mac. Background load and cache conditions vary between sessions.

| Median of 16 per workload | Barc 1 retested | Barc 3 | Pi Preview 15 previously |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 163.27 | 5.22 | 13.38 |
| 500 links · page work in ms | 177.55 | 16.51 | 22.62 |
| 24 links · summed process RSS in MiB | 667.92 | 226.17 | 890.08 |
| 500 links · summed process RSS in MiB | 693.00 | 230.05 | 896.16 |
| 24 links · first frame in ms | 261.29 | 263.58 | unavailable |
| 500 links · first frame in ms | 260.20 | 276.95 | unavailable |
| Bundle size in MiB | 26.93 | 36.70 | 459.47 |

Page work ranges were 4.96–5.68 and 16.27–18.16 ms. The first decoded frame arrived 0.9% and 6.4% later than in build 1. That frame may show an empty outer document. The streaming test passed 78 comparisons against independent full captures. Median receipt time for small updates was 18.69 ms with the row stream and 35.43 ms with full snapshots, at medians of 18,476 and 239,972 encoded bytes. Recompute with `python3 Tests/compare_runs.py Tests/r3`. The original method and caveats follow below.

### What changed

The [fork](Engine/README.md) now validates the font index while the host sets up the target. In [24 alternating engine pairs](Tests/fonts7.json) per workload the medians for page work fell from 8.83 to 5.03 ms and from 20.26 to 16.64 ms. Both engines received the same script. The test used the pipe directly and excluded pair 0. It differs from the app benchmark. Earlier tests also covered [optimization flags](Tests/opt3.json), [reversed order](Tests/opt3-reverse.json) and [deferring the media bridge](Tests/lazy7.json). The latter exposed a separate issue with simultaneous large messages. The previous helper stalled during the first overlapping screenshot and stylesheet exchange. The new one passed 30 exchanges. The unsigned helper SHA-256 is `c5c05bc303824125fb585ab4cb55a0ec690b47424bcd9acc5ef712c8ef57d2fe`.

The release passed 29 Blood tests, 203 integrated app checks, 11 checks in the sidebar run and 5 in the animation run. The opening scene at 2560 × 1600 matched 3,170,380 of 4,096,000 pixels exactly. 3,974,084 pixels were within five levels per RGB channel of Pi’s [published reference](https://github.com/ChrisCoder9000/pi-for-mac/blob/c2606bd139523a2afeec5efd4eca70b65cf21f53/docs/pi/welcome.png). All thirteen cues advanced in 18.43 seconds. This is one scene and a timing check. Full visual and behavioral parity remain open.

## Build 2 · Blood Browser fork · 2026-12-26

[First run](Tests/r2-first.json) · [Reversed run](Tests/r2-second.json) · [Pixel and timing samples](Tests/r2-frames.json) · [Reproduce](README.md) · [Coverage](Parity.md)

Barc’s new release executable completed both page tests faster than the previous release in **32 of 32 pairs**. The last column is the historical Pi result on the same Mac and fixtures. No Chromium engine was run during the new tests. The Pi and new Barc numbers come from separate sessions with different background load. Only the two Barc builds were paired.

| Median of 16 launches per workload | Barc 1 retested | Barc 2 | Pi Preview 15 previously |
| --- | ---: | ---: | ---: |
| 24 links · page work in ms | 181.37 | 11.67 | 13.38 |
| 500 links · page work in ms | 518.15 | 27.27 | 22.62 |
| 24 links · summed process RSS in MiB | 615.60 | 245.94 | 890.08 |
| 500 links · summed process RSS in MiB | 401.69 | 250.33 | 896.16 |
| 24 links · first frame in ms | 470.98 | 299.80 | unavailable |
| 500 links · first frame in ms | 739.09 | 362.44 | unavailable |
| Bundle size in MiB | 26.93 | 30.50 | 459.47 |

The larger page still took about 21% longer than the earlier Pi median. Each release ran in a fresh home with the same test and workload order as the original study below. The host stayed in use. A prior attempt timed out after the first five complete pairs when local disk space fell to 4.2 GiB and macOS began evicting files. Those incomplete measurements are excluded. Both rounds were restarted from local cache using the same release executables and unchanged harness. The complete samples retain every slow trial. The build 2 ranges were 10.65–14.17 and 24.80–70.58 ms for page work. Run `python3 Tests/compare_runs.py Tests/r2` for all ranges and paired ratios.

The [fork](Engine/README.md) prepares system font metadata once and sends changed image rows to Barc. A separate experiment compared full capture with the incremental stream on one engine build. Six alternating pairs changed a small fixed block 16 times each at 960 × 700 CSS pixels and 2× scale. Median time from command dispatch to receipt of the encoded frame fell from **35.44 to 18.67 ms**. Median base64 payload fell from **239,972 to 18,476 bytes**. All 78 comparisons with independent full captures matched, including after scrolling and resizing. These times include the different stream intervals. They exclude native display latency. The timed mutations include an explicit layout read on both paths. The additional DOM text check per incremental run omits it.

The release passed 22 Blood tests and 106 offscreen application assertions including HTTPS, four-pane drafts, folder copies, a fresh engine restoring sealed site data, restricted-mode uploads and downloads. The Keychain path, physical dialogs and network accounts were not exercised. Source ID for the unsigned helper was SHA-256 `72996bcad8ac9ef802d75ba30be23014d553c1dbc7df727e70c84765c94b2f7e`.

## Original comparison · Build 1

2026-12-26 · [Release samples](Tests/results.json) · [Reverse-order samples](Tests/repeat.json) · [Coverage and blockers](Parity.md) · [Repeat the tests](README.md)

**Pi completed the local DOM workloads faster. Barc had a smaller bundle and lower median summed process RSS.** Every measured page returned the expected counts and dimensions. Timings varied substantially, particularly for Barc. These workloads cannot establish general browsing, battery or startup performance.

The cells show the median followed by the full range for 16 trials per app and workload. Lower is better for each row.

| Measure | Pi Preview 15 | Barc |
| --- | ---: | ---: |
| 24 links · page work, ms | 13.4 (9.2–60.7) | 280.0 (194.9–2,239.4) |
| 24 links · summed RSS, MiB | 890.1 (773.4–893.7) | 645.2 (189.7–737.6) |
| 500 links · page work, ms | 22.6 (13.4–74.5) | 341.4 (179.8–4,214.8) |
| 500 links · summed RSS, MiB | 896.2 (792.3–919.9) | 514.3 (147.3–703.3) |
| Bundle size | 459.47 MiB | 26.93 MiB |

**Launch order mattered.** Barc’s median time on the 500-link workload was 237 ms when launched first in a pair and 1,580 ms when launched second. On the smaller workload those numbers were 218 ms and 1,541 ms. The test alternated order and retained slow runs. The Mac was under concurrent load. The comparison cannot assign the variation to a single cause.

Barc’s time from launch to first decoded frame in milliseconds was 359.6 (306.2–2,681.8) on the small document and 406.3 (288.9–4,578.3) on the large one. There is no comparable Pi frame timestamp. A frame can arrive before the target document finishes.

The [earlier build](Tests/before.json) recorded median page times of 201.96 ms and 194.50 ms for Barc and 19.88 ms and 23.71 ms for Pi, in ascending workload size. It is excluded from the release medians. The change in when Barc starts streaming showed no reliable speedup. Further work should isolate time spent rasterizing and encoding frames on an otherwise idle Mac.

## How the comparison ran

The hardware was a 16 GiB M1 Pro on macOS 27.2.1 with Xcode 27.3. The release executables ran one at a time on a shared Mac. Each of two rounds had one excluded warm-up per app and workload, then eight pairs alternating which app launched first. The second round reversed both workload order and launch order. Across the two rounds there were 64 measured launches and eight warm-ups. Every launch had a new temporary home, workspace, and browser session. File and network caches on the host were left intact.

- Barc 0.1.0 build 1 used Blood 0.0.23 in release mode, Swift `-O` and the native arm64 Blood Browser 0.1.1 helper. It received a loopback URL in fixture mode. The native window stayed offscreen.
- [Pi Preview 15](https://github.com/ChrisCoder9000/pi-for-mac/tree/c2606bd139523a2afeec5efd4eca70b65cf21f53) used its own release-mode local build with its original engine. The local package was staged outside the synced folder to avoid Finder metadata during ad hoc signing. Its source checkout remained clean. It ran in its background test mode and opened the URL through its command file. Both signatures passed deep and strict verification.
- During calibration Pi's outer page height varied by 40 pixels. The measured runs therefore used an identical 960 × 700 CSS pixel iframe at 2× in both apps. The server timed the request for the frame document through receipt of its JavaScript result POST. This includes local network scheduling, HTML, DOM work and JavaScript. The test excludes opening the outer page, and it cannot tell when the user could see or interact with the result.
- Each test generated a linked list, read all link text repeatedly, changed styles, forced layout and clicked a button in script. The 24-link test required 2 clicks, 316 accumulated text characters and 1,584 summed pixels. The 500-link test required 12 clicks, 46,680 characters and 143,000 pixels. The harness rejects any mismatch.
- RSS sums the root and its descendants from `ps` 1.25 seconds after the page responded. Shared memory can appear more than once. This measures one active tab and includes UI and renderer processes. It cannot predict physical RAM savings, long-running memory or power consumption. Bundle size sums file sizes excluding symlinks.
- The raw data also include spawn to result. Pi polls a command file while Barc receives a URL at launch. Those paths have different overhead, so a startup comparison would be misleading. Barc’s first decoded frame can show an empty outer document while the iframe still loads.
- Each check object in the JSON applies to all eight results for that app and workload. Values in the metric arrays follow pair order. The earlier build predates first-frame timing. The final build requests the initial stream on DOM readiness or after 180 ms, whichever comes first. Other changes include test file handling, request filters, URL aliases and switcher contrast. This was a repeat comparison, with more than one variable changed.

## Functional evidence

All 12 Blood tests passed uncached in release mode and separately under AddressSanitizer. All 62 release app assertions passed, including the two public HTTPS checks. The full [exercise source](Mac/Exercise.swift) distinguishes model actions, synthetic responder input, engine events and rendered content. The app tests used Pi’s invented sidebar fixture and disposable web profiles. No real account, browser history, passwords, physical keyboard shortcuts or system file panels were used.

The benchmark reported no AudioContext, MediaRecorder, RTCPeerConnection or WebGPU on Barc. Pi exposed all four. Those differences, the [engine’s media limits](https://github.com/context-dot-dev/blood-browser/blob/v0.1.1/docs/SUPPORT.md) and the remaining [feature gaps](Parity.md) rule out a 1:1 result.
