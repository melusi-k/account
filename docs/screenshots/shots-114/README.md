# Screenshots from run 114

- Head these screenshots were taken from: `674c5da2fa08e2b0d2f7be3c354aa3c0992ff025`
- Run: https://github.com/melusi-k/account/actions/runs/52656568225
- Triggered by: workflow_dispatch
- main at publish time: `b138c8c756161bf1ee235af24f8b43153243f755`
- main moved during the run: yes, main is now b138c8c756161bf1ee235af24f8b43153243f755
- appearances present: dark light 

walkthrough-timings.log is what the app wrote while the tour typed into the note field
(#197). A main-thread-stall line immediately before a note-focus-lost means the app held
the main thread at that moment. A focus loss with no stall in front of it is
inconclusive: the probe keeps only gaps over 150ms and looks back three seconds.
