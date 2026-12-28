# What ETA Player does, on the Mac and on Windows

Both are made from the same code where it is about music: reading tags, tempo and key, the orders, the search and which covers are the same are in [eta-library](https://github.com/etaaudio/eta-library)'s C, and both are tested with its `tests/answers.txt`. The windows, menus and drawing are each system's own, so those can differ.

A pull request that adds or changes a feature changes its row here: **yes**, **no** (it isn't planned, or can't be there) or **to do**. `tests/features.sh` checks the table, and reminds you when a change is in one app only.

| Feature | Mac | Windows |
|---|---|---|
| Library as a row of covers | yes | yes |
| Order by color, tempo, genre, format, artist | yes | yes |
| Decade, an order of its own: by when an album first came out, to the day where the tags have it | yes | yes |
| The genre, format, letter or decade you are in, large above the covers, and the sections' names along the bar | yes | yes |
| An original date in the tags wins over that of a later edition | yes | yes |
| Another click on Tempo: by key | yes | yes |
| Double-click on Genre or Format: by both | yes | yes |
| Faster scrolling after 20 albums | yes | yes |
| Double-click on a cover plays the album | yes | to do |
| Search with typos, colors, fields and suggestions, artists among them | yes | yes |
| A color wheel for the covers (`color:`), and Add All | yes | yes |
| Search for what is on a cover (`cover:`) | yes | no |
| Albums with the same cover are one, formats as versions | yes | yes |
| Copies without a cover join their album | yes | yes |
| Discs in the order of their numbers | to do | yes |
| Tempo or key is remembered after a restart | yes | yes |
| Many files at once while reading folders | yes | to do |
| Tempo and key of songs without tags | yes | yes |
| Tempo and key of DSD files | to do | to do |
| Playlist | yes | yes |
| A folder dropped on the playlist, or chosen with Add Music there, joins the library too | yes | yes |
| Radio: only by a double-click on Playlist; stations of one's own and a search in Radio Browser | yes | to do |
| Play modes and the receiver's details | yes | yes |
| Plays on the computer's own outputs, past its mixer (Windows: WASAPI exclusive, Mac: Core Audio's hog mode) | yes | yes |
| Converts and dithers what such an output can't play, if wanted | yes | yes |
| Volume for such an output, with dither | yes | yes |
| A sample rate of one's own for each such output, from those it has; screens start with 48 kHz | yes | yes |
| Crossfeed for headphones, as in BAE, for each such output | yes | yes |
| Crossfeed's window with the stage and settings of one's own | yes | yes |
| Crossfeed as a resistor between the two sides | yes | to do |
| Album Queue: long DSD songs that don't fit in the computer's memory load while they play | yes | yes |
| Plays songs as DSD64 to DSD256 (DoP) on such an output, with BAE's two modulators | yes | yes |
| DSD songs on such an output are converted to PCM, and go as DoP only if the user chooses it | yes | to do |
| DSD a receiver's DAC can't play is converted to PCM, with dither | yes | yes |
| Dither for a receiver: automatic, on (also for other apps' sound) or off | yes | yes |
| Crossfeed for headphones on a receiver | yes | yes |
| Crossfeed at the top of the window, whatever plays the music: on the Mac the headphones in the bar, a double-click turns all sound modes on or off; in the menu of the three dots on Windows | yes | yes |
| One switch at the top for crossfeed, dither and the DSD modes, as in Lyte: in the bar on the Mac, in that menu on Windows | yes | yes |
| ASIO drivers, with DSD as it is | no | yes |
| A Stop button in the player, which releases the output | yes | yes |
| Small player | yes | yes |
| The song's name in the player opens its album; the song and its album are marked in the library | yes | yes |
| Small covers of the library are kept on this computer, so that they show at once | yes | yes |
| Large covers are kept, too | yes | no |
| cover.jpg or cover.png in an album's folder goes before the picture in the songs | yes | to do |
| In a folder below Unsorted the songs that don't say their album are one mix, with a cover made of theirs; the others are under their album, and songs of 20 minutes or more stand alone | yes | to do |
| The releases of an album (MFSL, anniversary or remaster, original) are one, with a slider between them; songs a release lacks come from the others | yes | to do |
| Albums with the same songs, or with the same album and artist in their tags, are one, whatever their covers; below Unsorted/Mixes the album is enough | yes | to do |
| Songs in Unsorted that belong to no album are one, "Singles", the last in every order | yes | to do |
| Songs in Unsorted without any tags are one album, "Unsorted", with Tidy Up Library's icon over its songs | yes | to do |
| Songs that don't say their album count as part of the one they are beside, if at least half of the folder is that album or the folder has its name; it shows Tidy Up Library's icon | yes | to do |
| Tidy Up Library's Sort offers to move songs without tags and loose pictures to the album with the same cover, or with a song of the same title and length, with an ETA Meta that knows "matches" | yes | to do |
| Media keys | yes | yes |
| Widget for the desktop | yes | no |
| Plays along with Apple's Music app | yes | no |
| Tidy Up Library (beta), with the ETA Meta engine | yes | yes |
| Its Covers step also saves a cover that is only inside the songs to the album's folder, as it is | yes | no |
| It also finds the album of songs without tags and of loose pictures by their look, for sorting later | yes | no |
| Album Art (beta): see every album's cover and pick another one, from the disk, online or a file of one's own, with the ETA Meta engine | yes | yes |
| Album Art shows an album's songs, and suggests an artist and title from the names of its files and folder when the tags don't have them | yes | to do |
| Album Art has a search icon on each album, which asks MusicBrainz at once | yes | to do |
| Release Dates (beta): find when each album first came out and add that to its files, with the ETA Meta engine | yes | yes |
| Updates for ETA Player and the receiver | yes | yes |
