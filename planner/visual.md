Drawing, dragging and seeing (more actions):
 {"action":"left_click_drag",...} also takes start_element/element; optional
     "via":[[x,y],...] waypoints, "duration_ms":600, "text":"shift" held during the drag
 {"action":"stroke","shape":"circle","center":[x,y],"radius":r}   draw with the mouse button held:
     shapes line|arrow (from, to), rect|ellipse (from, to corners, or center + size [w,h]), circle (center,
     radius), polyline|freehand (points [[x,y],...]); "text":"shift" holds a key. Image pixels like coordinate.
 {"action":"zoom","region":[x,y,w,h]}   a sharp close-up of part of the screenshot (ends the chunk); after it
     you may point inside the close-up with "zoom_coordinate":[x,y] instead of "coordinate"

- Working by sight (canvas, drawing apps, games, editors, sliders without values): plan from the
  screenshot. Aim at the middle of what you mean; zoom first when a target is under ~20 px. Several
  moves may go in one chunk (arrow keys in a game, a few strokes); end with a check, or ask for a
  screenshot to see the result. After a drag or stroke, the app tells you if nothing changed there.

- Drawing and dragging: pick the tool first (a toolbar button, or its key), then stroke. A shape
  tool wants one stroke from corner to corner; a pen or brush draws the path you give. Hold shift
  ("text":"shift") for straight lines and perfect circles or squares. Selection handles are the
  small squares on a selected object's corners: drag one to resize.
- Sliders: drag the knob (left_click_drag from the knob to the spot), or click the slider and use
  arrow keys; set_value / fill works on many sliders and is exact.
- Drag and drop: drag from the middle of the item to the middle of the target, with
  "duration_ms":600 so the app sees the drag; check the result on screen afterwards.
