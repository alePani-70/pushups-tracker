## Design notes

- **Glanceable hierarchy:** Pace, remaining time, and next interval are the three reading priorities. The countdown uses large tabular numerals to prevent shifting.
- **Round-screen layout:** Content follows the available circular width, keeping important information centered and reserving the perimeter for progress.
- **Accessible pace identification:** WALK, JOG, and RUN use one, two, and three chevrons respectively, alongside explicit labels and distinct colors.
- **Progress arc:** Represents completion of the current segment, not the entire workout. The interval index communicates overall progress.
- **Consistent controls:** Repeat previous on the left, Pause in the center, Skip on the right. Repeat is disabled during the first interval.
- **Automatic advancement:** No intermediate segment-complete screen. The display updates immediately while Dalia announces the next segment in Spanish.
- **Pause safety:** Pausing freezes progress and replaces running controls with Resume and Cancel. Cancellation is never directly accessible while running.
- **Cancellation behavior:** Start over and Not today both discard progress. Not today retains the transferred workout for another day. Keep paused provides a safe escape.
- **Audio:** The Ready screen shows Spanish voice availability through a compact headphone indicator, avoiding persistent audio clutter during running.
- **Completion:** Automatic saving and syncing eliminate an extra confirmation step. Once complete, the watch waits for another workout from the phone.
- **OLED and color:** Pure black watch backgrounds maximize contrast. The accent gradient is reserved for advancing actions and active progress.
- **Implementation tradeoff:** These are static visual mockups. Production Wear OS controls should use density-independent sizing and expanded touch targets validated on physical Galaxy Watch hardware.
