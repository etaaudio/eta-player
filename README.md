<p align="center"><img src="https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/logo/eta-player.png" alt="ETA Player logo" width="128"></p>
<h1 align="center">ETA Player</h1>
<p align="center">Plays your music from a Mac or a Windows PC on a DAC across the room, bit-perfect.</p>

![ETA Player in dark mode: the demo library as a row of covers, with the sine-wave DSP icon in the top bar](docs/screenshots/full-window-dark.png)

<p align="center"><img src="https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/eta-search.png" alt="The search with the color wheel on blue, and the blue covers below it"></p>

![The playlist, with the receiver panel open: the path to the DAC and the four play modes](https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/eta-player.png)

**Install it from [ETA](https://github.com/etaaudio/ETA/releases/latest)**, which has the installer and everything else you need. This is the project of the app itself, for the Mac and for Windows.

- **Your library as a row of covers,** by color, tempo, key, genre, format, artist or decade, with a search that forgives typos.
- **DSP in the top bar:** a sine wave that opens one window with every effect, and an **All** switch on the Mac and on Windows.
- **Four play modes:** Quick, Everyday, Smooth and Stored, which sends whole songs ahead.
- **The path at a glance:** your computer, the receiver and the DAC. The line is green while music plays.
- **A small player** on Windows.

## DSP

![The DSP window under the top bar, with the All switch and rows for Crossfeed, BAE, Dither on Automatic, Volume, Sample Rate and ETA Filter, while an AAC song plays with ETA Filter and dither](docs/screenshots/dsp-window.png)

The sine wave in the bar is stepped while the sound modes are off, and smooth and orange while they are on. A click opens one **DSP** window with a row for each effect, what it does and what it is set to now. The **All** switch at the top turns the sound modes on or off together, on the Mac and on Windows, and a double-click on the icon does the same.

- **Dither** on **Automatic** dithers every lossy song, such as MP3, AAC and WMA, on this computer's own outputs. The DSP icon glows while a song gets dither. Lossless songs stay as they are until you switch something on.
- **ETA Filter** is a signed add-on that adds a little more sub-bass. With Dither on Automatic, a lossy song gets it by itself. Without the add-on, its row says that it isn't installed.
- **BAE** is a free add-on for this computer's own outputs, with B-Mode, Harmonics, Saturator and Convolution. **Get BAE…** downloads it from [etaaudio/eta-addons](https://github.com/etaaudio/eta-addons), and ETA Player loads it only with ETA's signature. Start with the volume low, because BAE can be loud.

BAE and ETA Filter work on this computer's own outputs, not on a receiver.

![ETA Player in light mode, with the DSP icon glowing while an AAC song plays with ETA Filter and dither](docs/screenshots/full-window-light.png)

![ETA Player over a colorful desktop, its glass showing the colors behind it, with the DSP icon glowing](docs/screenshots/wallpaper-eta-filter.png)

## Album Art

![Album Art for an album without a cover: four pictures found on this Mac to choose from, a cleaned artist and album name for the online search, and Use This Cover](docs/screenshots/album-art-picker-picked.png)

**Album Art** (beta) shows every album's cover, and lets you pick another one from the album's folder, from an online search or from a file of your own. An album without a cover that has pictures in its folder shows how many, and shows the likeliest one faded until you choose it. **Pick Covers** goes through those albums one by one. The online search starts with a cleaned artist and album name, and the album's folder is shown as it is on the disk.

## Tidy Up Library

![Tidy Up Library (Beta), with Start, Quick Scan and Undo Last Move beside the list of steps](docs/screenshots/tidy-quick-scan.png)

**Tidy Up Library** (beta) finds duplicates, joins split albums, fixes tags and sorts songs into folders. **Quick Scan**, under **Start**, does the same steps, but compares only the start and the end of each song when it looks for duplicates, which is faster. What it finds that way is marked as probably the same and isn't ticked, and songs are compared in full before anything moves. **Start** still does the full scan.

## ODE beside βETA OS

If your receiver runs βETA OS and an update brings ODE, ETA Player asks "Install ODE beside βETA OS, and switch to it?" ODE goes into the empty space on the same card, and βETA OS stays. The Pi starts ODE once; if ODE doesn't come up, switch the Pi off and on, and βETA OS is back.

The pictures show the app on a Mac, with sample data. Under the [MIT licence](LICENSE); `windows/dsd.h`, `windows/stage.c` and `mac/App/Crossfeed.swift` are from [BAE Sender](https://github.com/etaaudio/bae-sender), under the [Mozilla Public License 2.0](https://mozilla.org/MPL/2.0/).

---

## For developers

| Part | What it does here |
|---|---|
| `mac/App`, `mac/Installer` | The app and the script that installs ETA's parts |
| `windows` | The app for Windows 10 and 11, in C; `app.h` says which file has what |
| [eta-library](https://github.com/etaaudio/eta-library) | The covers, the search and the index; its C reads and sorts music for both apps |
| [eta-radio](https://github.com/etaaudio/eta-radio) | Internet radio on the Mac: your stations, the search, and the stream |
| [FEATURES.md](FEATURES.md) | What each of the two apps can do, for every pull request to keep |
| [eta-sender](https://github.com/etaaudio/eta-sender) | The ETA output and the service that sends the music |

`git clone --recurse-submodules https://github.com/etaaudio/eta-player`, then `make -C mac` builds `mac/build/ETA Player.app` and `sh tests/mac.sh` tests it. On Windows, in an MSYS2 UCRT64 shell with gcc and make: `make -C windows` builds `windows/eta-player.exe`; it plays through the ETA that is installed. `sh tests/run.sh` tests its library, search and tags, on Linux too. [ETA](https://github.com/etaaudio/ETA) takes this project in, passes on its version and `eta-tui`, and makes the installer. Questions and problems: [ETA's issues](https://github.com/etaaudio/ETA/issues).
