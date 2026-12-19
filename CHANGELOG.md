# Changelog

Changes of this fork of [RaymonDev/soundstick](https://github.com/RaymonDev/soundstick).
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [1.1.0] - 2026-12-19

### Added

- **Choose the area**: a frame to drag and resize over the video, GIF or image, square or in any shape.
- **macOS app** in the menu bar and **portable Windows app** in the notification area, with **Open in browser** and **Stop**. Node.js, FFmpeg and yt-dlp are included.
- The app icon, without text, in `assets/`.

### Fixed

- A crop given to the API kept its proportions wrong on videos with non-square pixels.
