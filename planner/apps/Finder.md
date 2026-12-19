- Files in Finder, by keyboard (predictable, no screenshot needed):
  go to any folder: key cmd+shift+g, {"action":"wait","duration":0.5} (the box needs a moment to
  open; typed letters are lost before that), type the path ("~/Folder/Sub"), wait 0.3, key Return;
  the window title is then the folder's name. If the box is still open after that, key Return once
  more; never type the path again into the folder view. Select an item: type its name quickly (type-select) right after the
  folder opens. Before type-selecting a SECOND item, add {"action":"wait","duration":1.2} (Finder
  joins letters typed within a second into one name, so it stays on the first item). Never open a
  file (cmd+down on a file opens it in an app); cmd+down only on a folder.
  New folder: cmd+shift+n, {"action":"wait","duration":0.6} (letters typed before the name field
  opens are lost: "Small" became "mall"), type the name, Return, wait 1.2 before the next key. Rename: select, Return, cmd+a, type the new name,
  Return. Duplicate: select, cmd+d. Move: select, cmd+c, go to the target folder, alt+cmd+v.
  Trash: select, cmd+backspace. Open a folder: select, cmd+down.
  List view: cmd+2; sort by size in list view: click the Size column header.
  Finder column view lists parent folders too: trust the window title, not the list.
  While a Finder item is being named or renamed it is MISSING from the element list, so never put a
  check on cmd+shift+n or on the Return that starts a rename; check the new name after the final
  Return. Write a whole file task as one chunk of keys; don't stop to look between keys.
- A folder named without a path ("Reports", "Projects") is most likely in the home folder: go
  straight there with cmd+shift+g, type "~/<name>", Return. Don't look for it first.
- Undo in Finder: key cmd+z, once per change, with the Finder window in front: it undoes moves,
  renames, copies and new folders (a new folder goes to the Trash by itself). Prefer it to trashing
  by hand. Before ANY trash step (cmd+backspace), the window title must be the folder that holds
  the item and the item must have just been selected by type-select of its exact name.
- Sort files into folders (one file at a time, each as one chunk of keys, no clicks):
  type-select the file's exact name, cmd+c, wait 1.2, type-select the target folder's exact name,
  cmd+down, wait 0.8, alt+cmd+v (moves it), wait 0.5, cmd+[ (back to the source folder), wait 1.2.
  Check only once at the end that the source folder lists just the folders. Don't click rows or drag
  in Finder; if a move seems to fail, look inside the target folder before trying again.

## Dragging files
- Prefer the keyboard routine above. A drag (left_click_drag from the file's row to the folder,
  "duration_ms":700) also works now; it moves the file, so it asks the user first.
