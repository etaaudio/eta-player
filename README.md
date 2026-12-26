<p align="center"><img src="https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/logo/eta-player.png" alt="ETA Player logo" width="128"></p>
<h1 align="center">ETA Player</h1>
<p align="center">Plays your music from a Mac on a DAC across the room, bit-perfect.</p>

![The library in ETA Player: Miles Davis albums as a row of covers](https://raw.githubusercontent.com/etaaudio/ETA/main/docs/images/eta-library.png)

**Install it from [ETA](https://github.com/etaaudio/ETA/releases/latest)**, which has the installer and everything else you need. This is the Mac app's own project; the Windows app is in ETA.

- **Your library as a row of covers,** by color, tempo, genre or format, with a search that forgives typos.
- **Four play modes:** Quick, Everyday, Smooth and Stored, which sends whole songs ahead.
- **The path at a glance:** your Mac, the receiver and the DAC. The line is green while music plays.
- **A small player and a widget** for the desktop.

The picture uses sample data. Under the [MIT licence](LICENSE).

---

## For developers

| Part | What it does here |
|---|---|
| `mac/App`, `mac/Installer` | The app, its widget, and the script that installs ETA's parts |
| [eta-library](https://github.com/etaaudio/eta-library) | The covers, the search and the index |
| [eta-sender](https://github.com/etaaudio/eta-sender) | The ETA output and the service that sends the music |

`git clone --recurse-submodules https://github.com/etaaudio/eta-player`, then `make -C mac` builds `mac/build/ETA Player.app` and `sh tests/mac.sh` tests it. [ETA](https://github.com/etaaudio/ETA) takes this project in, passes on its version and `eta-tui`, and makes the installer. Questions and problems: [ETA's issues](https://github.com/etaaudio/ETA/issues).
