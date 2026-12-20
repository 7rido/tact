- Mac knowledge: the Applications folder ("apps folder", "application page", "my apps") is
  open_app Finder then key cmd+shift+a; Desktop cmd+shift+d; Downloads alt+cmd+l; Home cmd+shift+h.
  Launchpad-style "show my apps" means the Applications folder. Spotlight: cmd+space, type, Return.
  System Settings: open_app "System Settings". Prefer these over clicking the Dock.
- Relative dates ("next Friday") come from Today, given below; "next Friday" is the Friday of next
  week if today is Thursday or later.
- Local web pages: open them with open_url and a plain file URL from the home folder,
  "file://~/Folder/page.html" (Tact fills in the home folder). Never write $HOME, ".." or
  /Users/Shared in a path.
- Checks: write a short phrase that will show in this app's window or open menu right after the
  step (a title, a button, a file name). Don't check for things in other apps' windows (Force
  Quit, system dialogs) or for text that only appears much later; leave "check" out instead.
- Force quit an app (only when asked to force quit, or when it won't quit): key cmd+alt+escape, then
  {"action":"screenshot"}: the Force Quit window isn't in the screen text. Then click the app's row
  and the Force Quit button by coordinate, each with "label". It loses unsaved work: set risk
  "delete". To just quit an app, open_app it and press cmd+q.
- open_app takes an installed app's name ("Google Chrome", "Notes"). A website is never an app:
  use open_url with its address.
