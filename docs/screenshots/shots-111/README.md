# Screenshots from run 111

- Head these screenshots were taken from: `34f0112fc304b0550cd12b2e2c4182a6d1a6634e`
- Run: https://github.com/melusi-k/account/actions/runs/52487170540
- Triggered by: schedule
- main at publish time: `34f0112fc304b0550cd12b2e2c4182a6d1a6634e`
- main moved during the run: no, main is still at this head

walkthrough-timings.log is what the app wrote while the tour typed into the note field
(#197). A main-thread-stall line immediately before a note-focus-lost means the app held
the main thread at that moment. A focus loss with no stall in front of it is
inconclusive: the probe keeps only gaps over 150ms and looks back three seconds.
