<p align="center"><img src="https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/logo/eta-player.png" alt="ETA Player logo" width="128"></p>
<h1 align="center">ETA Player</h1>
<p align="center">Plays your music from a Mac or a Windows PC on a DAC across the room, bit-perfect.</p>

![The library in ETA Player: Miles Davis albums as a row of covers](https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/eta-library.png)

<p align="center"><img src="https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/eta-search.png" alt="The search with the color wheel on blue, and the blue covers below it" width="74%"> <img src="https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/eta-small.png" alt="The small player: the cover, the song, and the buttons" width="24%"></p>

![The playlist, with the receiver panel open: the path to the DAC and the four play modes](https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/eta-player.png)

**Install it from [ETA](https://github.com/etaaudio/ETA/releases/latest)**, which has the installer and everything else you need. This is the project of the app itself, for the Mac and for Windows.

- **Your library as a row of covers,** by color, tempo, key, genre, format, artist or decade, with a search that forgives typos.
- **Four play modes:** Quick, Everyday, Smooth and Stored, which sends whole songs ahead.
- **The path at a glance:** your computer, the receiver and the DAC. The line is green while music plays.
- **A small player,** and on the Mac a widget for the desktop.

The pictures show the app on a Mac, with sample data; the color wheel is new in 2.0.6. Under the [MIT licence](LICENSE); `windows/dsd.h`, `windows/stage.c` and `mac/App/Crossfeed.swift` are from [BAE Sender](https://github.com/etaaudio/bae-sender), under the [Mozilla Public License 2.0](https://mozilla.org/MPL/2.0/).

---

## For developers

| Part | What it does here |
|---|---|
| `mac/App`, `mac/Installer` | The app, its widget, and the script that installs ETA's parts |
| `windows` | The app for Windows 10 and 11, in C; `app.h` says which file has what |
| [eta-library](https://github.com/etaaudio/eta-library) | The covers, the search and the index; its C reads and sorts music for both apps |
| [eta-radio](https://github.com/etaaudio/eta-radio) | Internet radio on the Mac: your stations, the search, and the stream |
| [FEATURES.md](FEATURES.md) | What each of the two apps can do, for every pull request to keep |
| [eta-sender](https://github.com/etaaudio/eta-sender) | The ETA output and the service that sends the music |

`git clone --recurse-submodules https://github.com/etaaudio/eta-player`, then `make -C mac` builds `mac/build/ETA Player.app` and `sh tests/mac.sh` tests it. On Windows, in an MSYS2 UCRT64 shell with gcc and make: `make -C windows` builds `windows/eta-player.exe`; it plays through the ETA that is installed. `sh tests/run.sh` tests its library, search and tags, on Linux too. [ETA](https://github.com/etaaudio/ETA) takes this project in, passes on its version and `eta-tui`, and makes the installer. Questions and problems: [ETA's issues](https://github.com/etaaudio/ETA/issues).
