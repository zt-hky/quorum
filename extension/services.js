// What each service's page says about a call. Every reader takes what it finds and nothing it has to guess: a missing selector
// makes a signal disappear, never a wrong name.
//
// read() returns, or nothing when the frame has no call:
//   room      the meeting code, "" when the service shows none
//   sure      participants are on the page; false when only the hang-up button says there is a call
//   tiles     [{ id, name, self, el, meters, lit }]  people shown on a tile; `meters` are the small things that move with a voice,
//             `lit` is true while the page marks the tile as speaking
//   roster    [{ name, self, speaking }]            the participants panel, when open
//   captions  [{ el, name, text }]                  live captions, when the user has them on
//   me        the user's own name, when the page says it apart from the above
(() => {
  const clean = (text) => (text || "").replace(/\s+/g, " ").trim();
  const all = (selector, root = document) => [...root.querySelectorAll(selector)];
  const SELF_MARK = /\((?:[^()]*,\s*)?(?:you|me|bạn|tôi)\)/i;
  // What services append to a name; the person is the same without it.
  const TAGS = /\s*\((?:(?:[^()]*,\s*)?(?:you|me|bạn|tôi)|host|co-host|guest|unverified|external|organi[sz]er|khách)\)\s*$/i;
  function person(text) {
    let name = clean(text);
    while (TAGS.test(name)) name = name.replace(TAGS, "");
    // Icon names and timers are text too.
    return name && name.length <= 80 && !/^[a-z0-9]+(_[a-z0-9]+)+$|^[\d:]+$/.test(name) ? name : "";
  }
  // The page says when it hides a label from people, and icon names are text too.
  const HIDDEN = 'button, [role="button"], [role="tooltip"], svg, i, [aria-hidden="true"], [class*="icon" i], [class*="symbols" i]';
  /** "You" in the languages whose word is known here. */
  const YOU = /^(you|bạn)$/i;

  // MARK: Google Meet. Sources: Vexa gmeet-capture, Attendee, TranscripTonic, openminutes, Natively.

  const meet = {
    name: "Google Meet",
    match: (host) => host === "meet.google.com",
    read() {
      const room = (/^\/([a-z]{3}-[a-z]{4}-[a-z]{3})(?:$|\/)/.exec(location.pathname) || [])[1];
      if (!room) return;
      // Controls that only the user's own tile has.
      const SELF = '[data-self-name], [jsname="nsKqzb"], [jsname="Ac69Jc"]';
      // Classes Meet puts on the speaking ring and meter; they change every few months, and stale ones match nothing.
      const RING = ".Oaajhc, .HX2H7, .wEsLMd, .OgVli";
      const tiles = new Map();
      for (const el of all("[data-participant-id]")) {
        const id = el.getAttribute("data-participant-id"), media = el.getAttribute("data-tile-media-id");
        // A shared screen is a second tile of the same person, with a media id of its own.
        if (tiles.has(id) || (media && media !== id)) continue;
        const own = el.matches("[data-self-name]") ? el : el.querySelector("[data-self-name]");
        let name = person(own?.getAttribute("data-self-name"));
        let self = Boolean(own || el.querySelector(SELF));
        if (!name) {
          // Google marks people's names as not to be translated.
          for (const label of all('.notranslate, [translate="no"], [data-participant-name]', el)) {
            if (label.closest(HIDDEN)) continue;
            const text = clean(label.getAttribute("data-participant-name") || label.textContent);
            if (YOU.test(text)) self = true;
            else name = person(text);
            if (name || self) break;
          }
        }
        tiles.set(id, { id, name, self, el, meters: all('[jsname="QgSmzd"]', el), lit: el.matches(RING) || Boolean(el.querySelector(RING)) });
      }

      const roster = [];
      for (const row of all('[role="list"][aria-label="Participants" i] [role="listitem"], [role="list"][aria-label*="tham gia" i] [role="listitem"]')) {
        const name = person(row.getAttribute("aria-label"));
        if (name) roster.push({ name, self: SELF_MARK.test(row.textContent) });
      }

      const captions = [];
      const region = document.querySelector('[role="region"][aria-label*="caption" i], [role="region"][aria-label*="phụ đề" i]')
        || document.querySelector(".nMcdL")?.parentElement;
      for (const block of region?.children || []) {
        if (!block.querySelector("img")) continue;
        const name = clean((block.querySelector(".NWpY1d") || block.querySelector("span"))?.textContent);
        const text = (block.querySelector(".ygicle") || block.lastElementChild)?.textContent || "";
        if (name && text) captions.push({ el: block, name: YOU.test(name) ? "" : person(name), self: YOU.test(name), text });
      }

      // Before joining, the corner shows the Google account.
      const account = document.querySelector('[aria-label^="Google Account:"], [aria-label^="Tài khoản Google:"]');
      const me = person(account?.getAttribute("aria-label").split(":")[1]?.split(/[\n(]/)[0]);

      const sure = tiles.size > 0;
      const leave = all("i, .google-symbols, .google-material-icons").some((el) => el.textContent === "call_end");
      if (!sure && !leave) return { me };
      return { room, sure, me, tiles: [...tiles.values()], roster, captions };
    },
  };

  // MARK: Microsoft Teams, work and personal. Sources: Vexa teams-capture, Attendee, Live-Captions-Saver, Amazon LMA, EnviousWispr.

  const teams = {
    name: "Microsoft Teams",
    match: (host) => /^teams\.(microsoft\.com|live\.com|cloud\.microsoft)$/.test(host),
    read() {
      const OUTLINE = '[data-tid="voice-level-stream-outline"]';
      const MYSELF = /^myself video,\s*/i;
      const tiles = new Map();
      for (const el of all("[data-stream-type][data-tid]")) {
        if (/screen|shar/i.test(el.getAttribute("data-stream-type"))) continue;
        const name = person(el.getAttribute("data-tid"));
        if (!name) continue;
        const label = clean(el.closest("[aria-label]")?.getAttribute("aria-label"));
        const outline = el.querySelector(OUTLINE);
        // The class that draws the blue square, on the outline or on something around it inside the tile.
        const occluded = outline?.closest(".vdi-frame-occlusion");
        const tile = { id: name, name, self: MYSELF.test(label), el, meters: outline ? [outline] : [], lit: Boolean(occluded && el.contains(occluded)) };
        if (!tiles.has(name) || tile.self) tiles.set(name, tile);
      }

      const roster = [];
      for (const row of all('[data-tid^="participantsInCall-"]')) {
        const name = person(row.querySelector("span[title]")?.getAttribute("title") || row.getAttribute("data-tid").slice("participantsInCall-".length));
        if (name) roster.push({ name, self: SELF_MARK.test(row.textContent) });
      }

      // Authors and texts come in page order; a host's and a guest's wrappers differ, the two leaves do not.
      const captions = [];
      const authors = all('[data-tid="author"]'), texts = all('[data-tid="closed-caption-text"]');
      if (authors.length === texts.length) {
        texts.forEach((el, i) => captions.push({ el, name: person(authors[i].textContent), text: el.textContent }));
      }

      // Shown in the account menu once the user has opened it, and in a guest's lobby.
      const me = person(document.querySelector('[data-tid="me-control-displayname"]')?.textContent
        || document.querySelector('input[data-tid="prejoin-display-name-input"]')?.value);

      const sure = tiles.size > 0 && Boolean(document.querySelector(OUTLINE));
      const leave = document.querySelector('#hangup-button, [data-tid="hangup-main-btn"], [data-tid="hangup-leave-button"], [data-tid="anon-hangup-button"]');
      if (!sure && !leave) return { me };
      return { room: "", sure, me, tiles: [...tiles.values()], roster, captions };
    },
  };

  // MARK: Zoom web client. Sources: Vexa zoom-capture, EnviousWispr, openmeetings, voxtype.

  const zoom = {
    name: "Zoom",
    match: (host) => /(^|\.)zoom\.(us|com)$/.test(host),
    read() {
      // Only the small frames are people; the large one repeats a speaker, or whoever is pinned.
      const FRAMES = '[class*="speaker-bar-container__video-frame"], [class*="gallery-video-container__video-frame"]';
      const tiles = new Map();
      for (const el of all(FRAMES)) {
        const name = person(el.querySelector(".video-avatar__avatar-footer")?.textContent);
        if (!name) continue;
        const lit = el.matches('[class*="video-frame--active"]');
        const known = tiles.get(name);
        // Two frames with one name may be two people or one seen twice; either way the name is right.
        tiles.set(name, { id: name, name, self: false, el, meters: [], lit: lit || Boolean(known?.lit) });
      }

      const roster = [];
      for (const row of all(".participants-li")) {
        // "Stan (Host, me),computer audio muted,video off"
        const label = row.getAttribute("aria-label")?.match(/^(?:[^,(]|\([^)]*\))+/)?.[0]
          || row.querySelector(".participants-item__display-name")?.parentElement.textContent;
        const name = person(row.querySelector(".participants-item__display-name")?.textContent || label);
        if (name) roster.push({ name, self: SELF_MARK.test(label), speaking: Boolean(row.querySelector(".participants-icon__voip-speaking-icon")) });
      }

      const sure = tiles.size > 0 || roster.length > 0;
      if (!sure && !document.querySelector(".footer__leave-btn-container")) return;
      return { room: "", sure, tiles: [...tiles.values()], roster, captions: [] };
    },
  };

  globalThis.__quorumServices = [meet, teams, zoom];
})();
