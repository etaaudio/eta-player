# What ETA Player does, on the Mac and on Windows

Both are made from the same code where it is about music: reading tags, tempo and key, the orders, the search and which covers are the same are in [eta-library](https://github.com/etaaudio/eta-library)'s C, and both are tested with its `tests/answers.txt`. The windows, menus and drawing are each system's own, so those can differ.

A pull request that adds or changes a feature changes its row here: **yes**, **no** (it isn't planned, or can't be there) or **to do**. `tests/features.sh` checks the table, and reminds you when a change is in one app only.

| Feature | Mac | Windows |
|---|---|---|
| Library as a row of covers | yes | yes |
| Order by color, tempo, genre, format, artist, decade | yes | yes |
| The album that plays is marked among the covers | to do | yes |
| Another click on Tempo: by key | yes | yes |
| Double-click on Genre or Format: by both | yes | yes |
| The section you are in stands large above the covers, and the names along the bar are readable | to do | yes |
| The original release date counts, where a song has one | to do | yes |
| Faster scrolling after 20 albums | yes | yes |
| Double-click on a cover plays the album | yes | to do |
| Search with typos, colors, fields and suggestions, artists among them | yes | yes |
| A color wheel for the covers (`color:`), and Add All | yes | yes |
| Search for what is on a cover (`cover:`) | yes | no |
| Small covers of the library are kept on this computer, so that they show at once | to do | yes |
| Albums with the same cover are one, formats as versions | yes | yes |
| Copies without a cover join their album | yes | yes |
| Discs in the order of their numbers | to do | yes |
| Tempo or key is remembered after a restart | yes | yes |
| Many files at once while reading folders | yes | to do |
| Tempo and key of songs without tags | yes | yes |
| Tempo and key of DSD files | to do | to do |
| Playlist | yes | yes |
| Play modes and the receiver's details | yes | yes |
| Plays on the computer's own outputs, past its mixer (Windows: WASAPI exclusive, Mac: Core Audio's hog mode) | yes | yes |
| Converts and dithers what such an output can't play, if wanted | yes | yes |
| Volume for such an output, with dither | yes | yes |
| A sample rate of one's own for each such output, from those it has; screens start with 48 kHz | yes | yes |
| Crossfeed for headphones, as in BAE, for each such output | yes | yes |
| Crossfeed's window with the stage, the resistor and settings of one's own | yes | to do |
| Plays songs as DSD64 to DSD256 (DoP) on such an output, with BAE's two modulators | yes | yes |
| ASIO drivers, with DSD as it is | no | yes |
| Small player | yes | yes |
| Player's song name opens the album that plays | to do | yes |
| Media keys | yes | yes |
| Widget for the desktop | yes | no |
| Plays along with Apple's Music app | yes | no |
| Tidy Up Library (beta), with the ETA Meta engine | yes | yes |
| Choose or replace an album's cover (beta) | to do | yes |
| Updates for ETA Player and the receiver | yes | yes |
