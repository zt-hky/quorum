// Passes what call.js sees to the Quorum app. Each call frame has its own port and its own native host, so a closed tab ends its
// own call. Also keeps the extension as new as the app.
const HOST = "vn.io.kyng.quorum";

chrome.runtime.onConnect.addListener((frame) => {
  let host;
  frame.onMessage.addListener((event) => {
    try {
      if (!host) {
        host = chrome.runtime.connectNative(HOST);
        host.onMessage.addListener((message) => { if (message.kind === "hello") update(message.version); });
        host.onDisconnect.addListener(() => {
          void chrome.runtime.lastError; // Quorum is not installed on this Mac; try again with the next event.
          host = undefined;
        });
      }
      // A call inside an iframe does not know what its tab is called.
      if (event.kind === "call" && frame.sender.tab?.title) event.title = frame.sender.tab.title;
      host.postMessage(event);
    } catch {
      host = undefined;
    }
  });
  frame.onDisconnect.addListener(() => host?.disconnect());
});

function newer(a, b) {
  const x = a.split("."), y = b.split(".");
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const d = Number(x[i] || 0) - Number(y[i] || 0);
    if (d) return d > 0;
  }
  return false;
}

// The app rewrites the folder of the extension when it is updated. The browser keeps running the old code until it is reloaded.
async function update(version) {
  const running = chrome.runtime.getManifest().version;
  if (!version || !newer(version, running)) return;
  // Only the files this browser loads count: reloading older ones would go round in circles.
  const disk = await (await fetch(chrome.runtime.getURL("manifest.json"), { cache: "no-store" })).json();
  if (newer(disk.version, running)) chrome.runtime.reload();
}

// A tab that was open before the extension was installed or reloaded has no content script, or one that lost its extension.
chrome.runtime.onInstalled.addListener(async () => {
  for (const script of chrome.runtime.getManifest().content_scripts) {
    for (const tab of await chrome.tabs.query({ url: script.matches })) {
      // Discarded tabs and error pages refuse; they get the script when they load.
      chrome.scripting.executeScript({ target: { tabId: tab.id, allFrames: true }, files: script.js, world: script.world || "ISOLATED" }).catch(() => {});
    }
  }
});
