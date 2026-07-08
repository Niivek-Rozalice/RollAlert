# RollAlert

RollAlert is an Ashita v4 addon for Final Fantasy XI that tracks Corsair Phantom Roll timers and provides configurable visual and optional sound alerts when rolls are approaching expiration.

The addon is designed as an informational timer and alert tool only. It does not automate Phantom Roll, Double-Up, Fold, combat actions, targeting, movement, or decision-making.

## Features

* Tracks Corsair roll timers from incoming action packet results.
* Starts and refreshes timers only when a roll actually resolves.
* Handles Double-Up refreshes through packet-based roll result tracking.
* Removes timers on Bust detection.
* Clears timers on zone change or death.
* Optional Split Rolling mode for maintaining separate roll timers for different groups.
* Periodic active-buff reconciliation when Split Rolling is disabled.
* Configurable Phantom Roll merit
