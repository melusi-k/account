# Walkthrough timings from run 7

- Head this was taken from: `0c46a092b05572e1efcd0f756476fa38eec964ed`
- Run: https://github.com/melusi-k/account/actions/runs/52246836950

Suite: journey

With `timings` the images show the screen with nothing recorded and with one answer recorded.
With `journey` the file is what the labelled journey wrote while it typed a note, which is
where #197's focus loss happens. A main-thread-stall line immediately before a
note-focus-lost means the app held the main thread at that moment.

A focus loss with no stall in front of it is inconclusive, not the opposite finding: the
probe keeps only gaps over 150ms and looks back three seconds, so a brief stall, one just
outside that window, or a focus change from outside the app leaves the same shape. Read
the lines around the loss before concluding anything from it.

walkthrough-timings.log is the file the app wrote, which is what the export hands out.
