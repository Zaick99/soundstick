# Third-party software in the desktop apps

The macOS app and the Windows apps (installer and portable) carry these programs, unmodified, next to SoundStick Studio (MIT):

| Program | Licence | Source |
|---|---|---|
| Node.js | MIT and others | https://github.com/nodejs/node |
| FFmpeg (with x264, libwebp, Opus, LAME, dav1d) | GPL-2.0-or-later / GPL-3.0 | https://ffmpeg.org/download.html · Windows builds: https://github.com/BtbN/FFmpeg-Builds · macOS build: `desktop/macos/build-ffmpeg.sh` |
| yt-dlp | Unlicense (its binaries include GPL-3.0+ parts) | https://github.com/yt-dlp/yt-dlp |
| npm packages | see each folder in `node_modules` | `package-lock.json` |
