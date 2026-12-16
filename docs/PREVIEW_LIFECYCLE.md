# Preview lifecycle

Encoded media retains the existing 12 MiB limit, 32 MP source decode guard,
2048-pixel target edge, and animation limits of 120 frames, 4 MP source canvas,
and 16 MP total source-frame pixels. Only one presented frame is held per card.
Flutter codecs can cache internally; these limits are not a hard process-memory cap.

Codec calls share two active slots and at most eight waiting requests. Disposed,
backgrounded and offscreen cards cancel their waiting requests. Cancellation after
a lease handoff also releases the lease without running stale work. Full queues
show a retryable preview instead of retaining unbounded decode closures.

Animated grid previews are an opt-in persisted, portable preference. At most two
visible grid cards play concurrently; the viewer retains explicit Play/Pause.
Visibility intersects all ancestor scrolling viewports, TickerMode, lifecycle and
the OS/app reduced-motion choice. Provider downloads and private account policy
are unchanged. Static and over-budget animation codecs are disposed after their
first scaled frame. Scrolling an animated grid card out of its actual viewport
disposes its codec and keeps its current scaled frame; returning reloads playback.
If a frame call is in flight, codec disposal waits for that call's completion;
its stale frame is rejected and its decode slot is released. Hosted real scrolling
exposed that disposing first could strand both slots and prevent returning cards
from decoding. Retirement retains at most the two active calls, not a new queue.

The actual WidgetsBinding memory-pressure observer cancels queued codec work,
disposes codecs and offscreen frames, pauses animation and keeps at most the
current visible scaled frame. Reload is explicit after pressure; scrolling an
unloaded card back into view can reload its static preview. No claim is made about
Android trim signals until the hosted emulator has exercised them separately.
The Android producer now includes a separate prebuilt debug fixture target: the
host waits for its decoded/playing frame, sends `am send-trim-memory` with
`RUNNING_CRITICAL` to the owned API-35 emulator app, then requires an actual
WidgetsBinding pressure callback, released codec, retained visible frame and
successful explicit reload. Its fresh JSON is bound to the exact source SHA.
This simulates an OS trim callback; it does not claim physical-device memory
pressure or a hard Android process cap. The target is pending hosted validation.

Loading skeletons use a finite reveal, and desktop routes use a short fade/slide.
Reduced motion removes both reveals. Desktop scrollbars use the app accent and
rounded thumb; native Android/iOS route builders are retained.

Tests exercise bounded admission, cancel-before-work after handoff, the actual
memory-pressure observer, real GIF decoding/reload, two-player playback and
reduced motion. Qualification uses hosted Actions; a pending run is not evidence
of a passing release.

Search offers **Match similar previews**, off by default. As you browse, the
client can sample up to 96 displayed static thumbnails from public sources with
recognized reusable licenses. It reads only a small pixel grid from each
already decoded frame and processes it in memory. The shared Engine checks
the provider and license again and groups the fingerprints. Identical and
similar thumbnails are labeled as visually similar sources. Every source keeps
its own license, credit and original link. Turning matching off or starting
another search clears the samples.
