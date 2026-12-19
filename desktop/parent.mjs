// Loaded with `node --import` by the desktop launchers. They keep this process' stdin open:
// when it closes (Quit in the menu, or the launcher is gone) the server shuts down cleanly.
process.stdin.on('end', () => {
  if (!process.emit('SIGTERM')) process.exit(0);
});
process.stdin.on('error', () => process.exit(0));
process.stdin.resume();
