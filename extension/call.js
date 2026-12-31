// Watches the call that services.js reads and reports three things: the call started or ended, who is in it, who is speaking.
//
// Several signals say who speaks, and none is always there. A name is only sent when one of them says so:
//   the meter of a tile moving, the page marking a tile, the participants panel, live captions, and the audio itself once a
//   contributing source has been seen often enough together with one person's tile.
(() => {
  // Injected again after the extension reloads; a copy that still has its extension stays.
  if (globalThis.__quorumCall?.alive()) return;
  const service = globalThis.__quorumServices.find((s) => s.match(location.hostname));
  if (!service) return;

  const TICK = 200; // ms
  const WINDOW = 1200;
  const HANG = 700; // a meter that stood still this long has stopped speaking
  const METER_BUSY = 2; // looks with movement inside the window that mean speech; muting repaints a meter once
  const TILE_BUSY = 3; // the same for a whole tile, where other things move too
  const CAPTION_HOLD = 1500;
  const STALE = 10000; // a mark that has not changed this long in a hidden tab is a page that stopped drawing
  const GONE = 2000; // layouts change; a call that is away this long has ended
  const UNSURE = 15000; // a hang-up button without any participant: report it, so the app can say what is wrong
  const VOTES = 8, SHARE = 0.8; // to say whose a contributing source is
  const BEAT = 5000;

  const moved = new Map(); // participant id -> times at which their meter or tile moved
  const bars = new WeakMap(); // element -> how it looked at the last look
  const said = new WeakMap(); // caption -> its text at the last look
  const captioned = new Map(); // name -> when their caption last grew
  const people = new Map(); // participant id -> { base, name }; tiles leave the page when the layout changes, people do not
  const votes = new Map(); // contributing source -> participant id -> looks at which both spoke
  let renamed = {}, counts = {};
  let changed = new Set(); // elements mutated since the last look
  const audio = { heard: [], sources: 0 };

  let port, room, me = "", started = 0, goneAt = 0, unsureAt = 0, beat = 0, speaking = "", roster = "", title = "";
  let marked = "", markedAt = 0, meterSeen = false, stopped = false;

  /** A new person, or one who now goes by another name. Two in the call with one name are told apart by a number. */
  function learn(id, base, present) {
    const known = people.get(id);
    if (known?.base === base) return known.name;
    let name = base, n = 1;
    const taken = () => [...people].some(([other, p]) => other !== id && present.has(other) && p.name === name);
    while (taken()) name = `${base} (${++n})`;
    if (known) renamed[known.name] = name;
    people.set(id, { base, name });
    return name;
  }

  /** Whether an element or one of its children stands elsewhere than at the last look; style sheets change it without a mutation. */
  function barsMoved(el) {
    let result = false;
    for (const part of [el, ...el.children]) {
      const { backgroundPositionX, height, transform } = getComputedStyle(part);
      const now = `${part.getAttribute("class")} ${part.getAttribute("style")} ${backgroundPositionX} ${height} ${transform}`;
      if (bars.has(part) && bars.get(part) !== now) result = true;
      bars.set(part, now);
    }
    return result;
  }

  function animated(el) {
    return el.getAnimations({ subtree: true }).some(({ playState, effect }) => {
      if (playState !== "running" || effect?.getTiming().iterations !== Infinity) return false;
      const box = effect.target?.getBoundingClientRect();
      return box && box.width > 0 && box.width <= 40 && box.height <= 40;
    });
  }

  /** Who the tiles show as speaking. Meters that move are best; a page without any known meter is judged by what moves in a tile. */
  function byMeter(tiles, now) {
    const metered = tiles.some((t) => t.meters.length);
    meterSeen ||= metered;
    const fallback = !metered && !meterSeen;
    const out = [];
    for (const tile of tiles) {
      const parts = fallback ? (tile.el ? [tile.el] : []) : tile.meters;
      let move = false;
      for (const part of parts) {
        // A whole tile changes for many reasons; a repaint by style sheet is only read off meters.
        if (!fallback && barsMoved(part)) move = true;
        if (animated(part)) move = true;
        for (const el of changed) if (part.contains(el)) move = true;
      }
      const times = (moved.get(tile.id) || []).filter((t) => t > now - WINDOW);
      if (move) times.push(now);
      moved.set(tile.id, times);
      if (times.length >= (fallback ? TILE_BUSY : METER_BUSY) && times.at(-1) > now - HANG) out.push(tile.id);
    }
    return out;
  }

  function byMark(tiles, now) {
    let lit = tiles.filter((t) => t.lit).map((t) => t.id);
    // Every tile marked is how the page looks, not who speaks.
    if (tiles.length > 1 && lit.length === tiles.length) lit = [];
    const key = lit.join("\n");
    if (key !== marked) {
      marked = key;
      markedAt = now;
    }
    return document.visibilityState === "hidden" && now - markedAt > STALE ? [] : lit;
  }

  /** Learns whose each contributing source is from the moments when one is heard and one tile speaks. */
  function bySound(shown, self) {
    // A hidden tab may still show a mark from before it stopped drawing.
    if (document.visibilityState === "visible" && audio.heard.length === 1 && shown.size === 1 && !shown.has(self)) {
      const [id] = shown, source = audio.heard[0];
      if (!votes.has(source)) votes.set(source, new Map());
      votes.get(source).set(id, (votes.get(source).get(id) || 0) + 1);
    }
    const owner = (source) => {
      const tally = [...(votes.get(source) || [])];
      const total = tally.reduce((sum, [, n]) => sum + n, 0);
      return tally.find(([, n]) => n >= VOTES && n >= total * SHARE)?.[0];
    };
    return audio.heard.map(owner).filter(Boolean);
  }

  function count(key, n) {
    counts[key] = (counts[key] || 0) + (n ? 1 : 0);
  }

  function look(call, now) {
    const named = call.tiles.filter((t) => t.name);
    const present = new Set(named.map((t) => t.id));
    // The panel and the captions know people by name only; a name on one tile is that tile's person.
    const idOf = (name) => {
      const same = named.filter((t) => t.name === name);
      if (same.length > 1) return;
      return same[0]?.id ?? `name:${name}`;
    };
    for (const tile of named) {
      // The panel showed this person before a tile did.
      people.delete(`name:${tile.name}`);
      learn(tile.id, tile.name, present);
    }
    for (const row of call.roster) {
      const id = idOf(row.name);
      if (id?.startsWith("name:")) learn(id, row.name, present);
      if (row.self && id) me = people.get(id).name;
    }
    for (const tile of named) if (tile.self) me = people.get(tile.id).name;
    const self = [...people].find(([, p]) => p.name === me)?.[0];

    const meter = byMeter(named, now), mark = byMark(named, now);
    const shown = new Set([...meter, ...mark]);
    const sound = bySound(shown, self);
    const list = call.roster.filter((r) => r.speaking).map((r) => idOf(r.name)).filter((id) => people.has(id));

    for (const caption of call.captions) {
      const name = caption.self ? me : caption.name;
      if (said.has(caption.el) && said.get(caption.el) !== caption.text && name) captioned.set(name, now);
      // A block that appears after the first look is somebody starting to speak.
      else if (!said.has(caption.el) && started < now && name) captioned.set(name, now);
      said.set(caption.el, caption.text);
    }
    const hidden = document.visibilityState === "hidden";
    const bySeeing = counts.meter || counts.mark;
    const fromCaptions = [];
    for (const [name, at] of captioned) {
      if (at < now - CAPTION_HOLD) {
        captioned.delete(name);
        continue;
      }
      let id = idOf(name);
      // A name nobody else on the page has is only believed where the word for "you" is known.
      if (id?.startsWith("name:") && !people.has(id)) {
        if (!/^(en|vi)\b/.test(document.documentElement.lang)) continue;
        learn(id, name, present);
      }
      // Captions trail the voice, so they only speak where the tiles cannot.
      if (id && (hidden || id.startsWith("name:") || !bySeeing)) fromCaptions.push(id);
    }

    count("meter", meter.length);
    count("mark", mark.length);
    count("list", list.length);
    count("captioned", fromCaptions.length);
    count("sound", sound.length);
    return [...new Set([...meter, ...mark, ...sound, ...list, ...fromCaptions])].map((id) => people.get(id).name).sort();
  }

  function health(call, now) {
    return {
      ...counts,
      tiles: call.tiles.length, named: call.tiles.filter((t) => t.name).length, meters: call.tiles.filter((t) => t.meters.length).length,
      roster: call.roster.length, captions: call.captions.length, sources: audio.sources,
      matched: [...votes.values()].filter((tally) => Math.max(...tally.values()) >= VOTES).length,
      self: me ? 1 : 0, hidden: document.visibilityState === "hidden" ? 1 : 0, seconds: Math.round((now - started) / 1000),
    };
  }

  function send(event) {
    if (!chrome.runtime?.id) return stop(); // The extension was reloaded or removed; this copy is left over.
    try {
      if (!port) {
        port = chrome.runtime.connect();
        // The browser stopped the background: tell it everything again.
        port.onDisconnect.addListener(() => {
          port = undefined;
          roster = "";
          speaking = "";
          beat = 0;
        });
      }
      port.postMessage({ v: 1, at: Date.now() / 1000, service: service.name, room, ...event });
    } catch {
      stop();
    }
  }

  function end() {
    if (room === undefined) return;
    send({ kind: "end" });
    room = undefined;
    speaking = roster = title = marked = "";
    goneAt = unsureAt = 0;
    meterSeen = false;
    renamed = {};
    counts = {};
    moved.clear();
    captioned.clear();
    people.clear();
    votes.clear();
    port?.disconnect();
    port = undefined;
  }

  function tick() {
    if (!chrome.runtime?.id) return stop();
    const now = Date.now();
    let call = service.read();
    if (call?.me) me = call.me;
    if (call && call.room === undefined) call = undefined;
    // Without participants it may be a waiting room.
    if (call && !call.sure && room === undefined) {
      unsureAt ||= now;
      if (now - unsureAt < UNSURE) call = undefined;
    }
    if (room !== undefined && call?.room && call.room !== room) end();
    if (!call) {
      changed.clear();
      if (room === undefined) return;
      goneAt ||= now;
      if (now - goneAt >= GONE) end();
      return;
    }
    goneAt = 0;
    if (room === undefined) {
      room = call.room || crypto.randomUUID();
      started = now;
      beat = 0;
    }
    const active = look(call, now);
    changed = new Set();
    const names = [...new Set([...people.values()].map((p) => p.name))].sort();
    const key = JSON.stringify([names, me, renamed]);
    const due = now - beat > BEAT;
    if (key !== roster || document.title !== title || due) {
      roster = key;
      title = document.title;
      beat = now;
      send({ kind: "call", title, me, people: names, renamed, health: health(call, now), version: chrome.runtime.getManifest().version });
      renamed = {};
    }
    // Said again with every beat: the app may have just started.
    if (active.join("\n") !== speaking || due) {
      speaking = active.join("\n");
      send({ kind: "speaking", names: active });
    }
  }

  function fromPage({ source, data }) {
    if (source !== window) return;
    if (data?.quorum === "audio") {
      audio.heard = data.heard;
      audio.sources = data.sources;
    }
    if (data?.quorum === "me") me = data.name.trim();
  }

  const observer = new MutationObserver((records) => {
    for (const { target } of records) changed.add(target);
  });
  observer.observe(document.documentElement, { subtree: true, attributes: true, attributeFilter: ["class", "style"] });
  addEventListener("message", fromPage);
  const timer = setInterval(tick, TICK);
  const leaving = () => end();
  addEventListener("pagehide", leaving);

  function stop() {
    stopped = true;
    observer.disconnect();
    clearInterval(timer);
    removeEventListener("message", fromPage);
    removeEventListener("pagehide", leaving);
  }
  globalThis.__quorumCall = { alive: () => !stopped && Boolean(chrome.runtime?.id) };
})();
