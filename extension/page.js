// Runs in the page itself, where the call's connections are, and changes nothing the page can see. It reads which contributing
// sources are heard right now: Meet and Teams mix the call on the server and stamp every packet with the source that spoke, which
// keeps working in a hidden tab, when the page stops drawing. These are numbers; call.js learns whose. Zoom keeps the user's own
// name in a variable of the page, which is passed on too.
(() => {
  if (window.__quorumPage) return;
  window.__quorumPage = true;

  const connections = new Set(), receivers = new Set();
  const seen = new Map(); // source -> the time of its last packet at the last look
  const last = new Map(); // source -> when it was last heard

  const tell = (message) => window.postMessage(message, location.origin);

  // Connections made before this script arrived are found when the page next uses them.
  function watch(prototype, methods, set) {
    for (const method of methods) {
      const original = prototype?.[method];
      if (!original) continue;
      prototype[method] = function (...args) {
        set.add(this);
        return original.apply(this, args);
      };
    }
  }
  watch(window.RTCPeerConnection?.prototype, ["setRemoteDescription", "getStats", "getReceivers", "getTransceivers"], connections);
  watch(window.RTCRtpReceiver?.prototype, ["getContributingSources", "getSynchronizationSources"], receivers);

  function listen() {
    for (const connection of connections) {
      if (connection.connectionState === "closed") {
        connections.delete(connection);
        continue;
      }
      for (const receiver of connection.getReceivers()) if (receiver.track.kind === "audio") receivers.add(receiver);
    }
    if (!receivers.size) return;
    const now = Date.now();
    for (const receiver of receivers) {
      if (receiver.track?.readyState === "ended") {
        receivers.delete(receiver);
        continue;
      }
      if (receiver.track?.kind !== "audio") continue;
      for (const { source, timestamp, audioLevel } of receiver.getContributingSources()) {
        // The browser lists a source for seconds after it stops; only a new packet with sound in it counts.
        if (seen.has(source) && seen.get(source) !== timestamp && audioLevel > 0.01) last.set(source, now);
        seen.set(source, timestamp);
      }
    }
    // A hidden tab looks once a second at best, and one look may fall between two words.
    const hold = document.visibilityState === "hidden" ? 1500 : 300;
    const heard = [...last].filter(([, at]) => now - at <= hold).map(([source]) => source);
    tell({ quorum: "audio", heard, sources: seen.size });
  }

  setInterval(() => {
    try {
      listen();
      const name = window.MeetingConfig?.userName;
      if (typeof name === "string" && /(^|\.)zoom\.(us|com)$/.test(location.hostname)) tell({ quorum: "me", name });
    } catch {
      // Nothing here may disturb the call.
    }
  }, 200);
})();
