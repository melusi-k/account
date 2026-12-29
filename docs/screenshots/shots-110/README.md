# Screenshots from run 110

- Head these screenshots were taken from: `aaabf122f798b8279683b888f4647bd4c31d9826`
- Run: https://github.com/melusi-k/account/actions/runs/52480301684
- Triggered by: workflow_dispatch
- main at publish time: `34f0112fc304b0550cd12b2e2c4182a6d1a6634e`
- main moved during the run: yes, main is now 34f0112fc304b0550cd12b2e2c4182a6d1a6634e

walkthrough-timings.log is what the app wrote while the tour typed into the note field
(#197). A main-thread-stall line immediately before a note-focus-lost means the app held
the main thread at that moment. A focus loss with no stall in front of it is
inconclusive: the probe keeps only gaps over 150ms and looks back three seconds.
