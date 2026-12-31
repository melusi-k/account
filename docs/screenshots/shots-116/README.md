# Screenshots from run 116

- Head these screenshots were taken from: `1210887a2d9a425120a935c29bfff366c62c49e0`
- Run: https://github.com/melusi-k/account/actions/runs/52935088177
- Triggered by: schedule
- main at publish time: `1210887a2d9a425120a935c29bfff366c62c49e0`
- main moved during the run: no, main is still at this head
- appearances present: dark light 

walkthrough-timings.log is what the app wrote while the tour typed into the note field
(#197). A main-thread-stall line immediately before a note-focus-lost means the app held
the main thread at that moment. A focus loss with no stall in front of it is
inconclusive: the probe keeps only gaps over 150ms and looks back three seconds.
