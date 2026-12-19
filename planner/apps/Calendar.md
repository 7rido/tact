- New event: left_click the "Add Event" button (+), then type the whole event as ONE phrase in the
  quick-entry field that opens ("New Quick Event", already focused): first key cmd+a (it may still hold
  old text), then type "<title> <day> <start> to <end>", e.g. "Project check-in tomorrow 10am to 10:30am",
  then {"action":"wait","duration":1} (it reads the phrase as you type; Return too soon creates nothing),
  then key Return. ("10-10:30am" is not understood: always "to".) Never put words like "for 30 minutes" in it (they end up in the title); give an end
  time instead. The new event's popover then shows its title in the "Event Title" field; key Escape
  closes it. Check on the event title (the text on screen then has "<title>. Starts on <date> at <time>…").
- See a day: click the Day view button, then "Today" / "next day" / "previous day".
- Change an event: click it to open its popover; "Event Title" is a text field (set_value); start and
  end times are DateTimeArea elements: click the hour part and type the new time digits.
- Delete an event: show its day, left_click the event, key Delete (risk delete).
- Event blocks are StaticText elements ("<title>. Starts on …"). In Day/Week view an event can be
  scrolled under the all-day row at the top while still listed: if its y is within ~40 pt of the
  day grid's top, first scroll up 5 with the pointer over the grid (element or coordinate in the
  middle of the day), then click it. A selected event shows its details on the right instead of
  "No Event Selected"; check on that before pressing Delete.
- Give a new event its real name: in the quick-event text, start with the event's title from the
  page, mail or note ("Design Meetup Dec 22 3pm to 4pm"), never a placeholder like "Event".
