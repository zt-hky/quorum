import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { start, until } from "./browser.js";

let browser;
beforeAll(async () => { browser = await start(); }, 30000);
afterAll(async () => { await browser?.stop(); });

const MEET = "https://meet.google.com/abc-defg-hij";
const TEAMS = "https://teams.microsoft.com/v2/";
const ZOOM = "https://app.zoom.us/wc/123456789/start";
const ALL = ["Duy Tran", "Ky Nguyen", "Lan Anh"];

/** Everything the host hears about one service from now on. */
function listen(service) {
  const from = browser.messages().length;
  const events = () => browser.messages(from).filter((m) => m.service === service);
  const last = (kind) => events().filter((m) => m.kind === kind).at(-1);
  const speaking = () => last("speaking")?.names ?? [];
  const same = (a, b) => JSON.stringify(a) === JSON.stringify([...b].sort());
  return {
    events, last, speaking,
    /** Everybody who was ever reported as speaking. */
    heard: () => [...new Set(events().flatMap((m) => m.kind === "speaking" ? m.names : []))].sort(),
    says: (...names) => until(() => same(speaking(), names), 6000, () => `${service} speaking [${names}], got [${speaking()}]`),
    people: (...names) => until(() => same(last("call")?.people, names), 9000, () => `${service} people [${names}], got ${last("call")?.people}`),
  };
}

/** Seconds between the first message naming somebody and the first one without them after it. */
function span(log, name) {
  const spoken = log.events().filter((m) => m.kind === "speaking");
  const from = spoken.findIndex((m) => m.names.includes(name));
  const to = spoken.findIndex((m, i) => i > from && !m.names.includes(name));
  return spoken[to].at - spoken[from].at;
}

async function talk(tab, key, ms) {
  await tab.sim(`speak("${key}", true)`);
  await Bun.sleep(ms);
  await tab.sim(`speak("${key}", false)`);
}

describe("Google Meet", () => {
  let tab, log;
  beforeAll(async () => {
    log = listen("Google Meet");
    tab = await browser.open(MEET);
  });
  afterAll(async () => { await tab.close(); });

  test("the call, its title, its people and the user's own name", async () => {
    await log.people(...ALL);
    const call = log.last("call");
    expect(call).toMatchObject({ room: "abc-defg-hij", me: "Ky Nguyen", title: "Meet – Weekly sync", version: "1.2.0" });
    expect(call.health).toMatchObject({ tiles: 3, named: 3, meters: 3, self: 1 });
  }, 15000);

  test("silence, hover and a mute name nobody", async () => {
    await tab.sim('hover("lan")');
    await tab.sim('mute("duy")');
    await tab.sim('hover("lan")');
    await Bun.sleep(1500);
    expect(log.heard()).toEqual([]);
  });

  test("speakers take turns and overlap, with spans as long as the voice", async () => {
    await talk(tab, "lan", 2000);
    await log.says();
    expect(span(log, "Lan Anh")).toBeGreaterThan(1.4);
    expect(span(log, "Lan Anh")).toBeLessThan(3.2);
    await tab.sim('speak("duy", true)');
    await log.says("Duy Tran");
    await tab.sim('speak("lan", true)');
    await log.says("Duy Tran", "Lan Anh");
    await tab.sim('speak("duy", false)');
    await log.says("Lan Anh");
    await tab.sim('speak("lan", false)');
    await log.says();
  }, 20000);

  test("a shared screen is nobody; a late joiner and a namesake are people", async () => {
    await tab.sim('add("screen", "Lan Anh", { of: "lan" })');
    await tab.sim('add("mai", "Mai")');
    await tab.sim('add("twin", "Lan Anh")');
    await log.people(...ALL, "Lan Anh (2)", "Mai");
    await tab.sim('speak("twin", true)');
    await log.says("Lan Anh (2)");
    await tab.sim('speak("twin", false)');
    await log.says();
    await tab.sim('remove("twin")');
  }, 20000);

  test("a new name is reported as the same person", async () => {
    await tab.sim('rename("mai", "Mai Pham")');
    await until(() => log.events().some((m) => m.renamed?.Mai === "Mai Pham"), 3000, "rename");
  });

  test("live captions name somebody who has no tile, never the word for the user", async () => {
    await tab.sim('caption("Hoa Le", "good ")');
    await Bun.sleep(500);
    await tab.sim('caption("Hoa Le", "morning")');
    await log.says("Hoa Le");
    await log.says();
    // "You" is the user, not another person.
    await tab.sim('caption("You", "hi")');
    await Bun.sleep(500);
    expect(log.events().filter((m) => m.kind === "call").flatMap((m) => m.people)).not.toContain("You");
  }, 20000);

  test("the People panel adds those without a tile", async () => {
    await tab.sim('openPanel(["Ky Nguyen", "Vu Minh"])');
    await until(() => log.last("call").people.includes("Vu Minh"), 3000, "the panel");
  });

  test("leaving ends the call", async () => {
    await tab.sim("leave()");
    await until(() => log.last("end"), 5000, "end");
  });
});

describe("a hidden Meet tab", () => {
  test("the audio names a speaker who was seen with it, and nobody else", async () => {
    const log = listen("Google Meet");
    const tab = await browser.open(MEET);
    await log.people(...ALL);
    await tab.run("sim.sources.add(101)");
    await talk(tab, "lan", 2500);
    await tab.run("sim.sources.clear()");
    await log.says();

    const other = await browser.open("https://teams.microsoft.com/v2/");
    await other.sim("leave()");
    await until(() => tab.run("document.visibilityState === 'hidden'"), 3000, "the Meet tab to hide");
    // The page stops drawing: only the sound is left.
    await tab.run("sim.sources.add(101)");
    await log.says("Lan Anh");
    await tab.run("sim.sources.clear()");
    await log.says();
    // A source never heard together with a tile stays nameless.
    await tab.run("sim.sources.add(103)");
    await Bun.sleep(2500);
    expect(log.speaking()).toEqual([]);
    await tab.run("sim.sources.clear()");

    await tab.sim('caption("Duy Tran", "hello ")');
    await Bun.sleep(1200);
    await tab.sim('caption("Duy Tran", "there")');
    await log.says("Duy Tran");
    await log.says();
    await other.close();
    await tab.close();
  }, 40000);
});

describe("Microsoft Teams", () => {
  test("people without their tags, the user, marks, overlap and the end", async () => {
    const log = listen("Microsoft Teams");
    const tab = await browser.open(TEAMS);
    await log.people(...ALL);
    expect(log.last("call")).toMatchObject({ me: "Ky Nguyen", title: "Data sync | Microsoft Teams" });
    await tab.sim('add("screen", "Duy Tran", { share: true })');
    await tab.sim('hover("duy")');
    await Bun.sleep(1200);
    expect(log.heard()).toEqual([]);
    await talk(tab, "lan", 2000);
    await log.says();
    expect(span(log, "Lan Anh")).toBeGreaterThan(1.4);
    expect(span(log, "Lan Anh")).toBeLessThan(3.2);
    await tab.sim('openPanel(["Vu Minh"])');
    await log.people(...ALL, "Vu Minh");
    await tab.sim('speak("duy", true)');
    await tab.sim('speak("lan", true)');
    await log.says("Duy Tran", "Lan Anh");
    await tab.sim('speak("duy", false)');
    await tab.sim('speak("lan", false)');
    await log.says();
    await tab.sim("leave()");
    await until(() => log.last("end"), 5000, "end");
    await tab.close();
  }, 30000);

  test("live captions name a speaker", async () => {
    const log = listen("Microsoft Teams");
    const tab = await browser.open(TEAMS);
    await log.people(...ALL);
    await tab.sim('caption("Lan Anh (Guest)", "good morning")');
    await log.says("Lan Anh");
    await log.says();
    await tab.close();
  }, 20000);
});

describe("Zoom", () => {
  test("the meeting in its iframe: frames, the panel, the user", async () => {
    const log = listen("Zoom");
    const tab = await browser.open(ZOOM);
    await log.people("Duy Tran", "Lan Anh");
    expect(log.last("call")).toMatchObject({ title: "Zoom Meeting", me: "" });
    await tab.run('document.querySelector("#webclient").contentWindow.MeetingConfig.userName = "Ky Nguyen"');
    await until(() => log.last("call").me === "Ky Nguyen", 3000, "the name the page keeps");
    await Bun.sleep(1200);
    // The large frame repeats somebody and says nothing by itself.
    expect(log.heard()).toEqual([]);
    await talk(tab, "lan", 2000);
    await log.says();
    expect(span(log, "Lan Anh")).toBeLessThan(3.2);
    await tab.sim('openPanel(["Ky Nguyen (Host, me)", "Lan Anh", "Duy Tran"])');
    await log.people(...ALL);
    await tab.sim("talk(2, true)");
    await log.says("Duy Tran");
    await tab.sim("talk(2, false)");
    await log.says();
    await tab.sim("leave()");
    await until(() => log.last("end"), 5000, "end");
    await tab.close();
  }, 30000);
});

describe("the app", () => {
  test("not running breaks nothing, and hears of the call once it is there", async () => {
    browser.removeHost();
    const log = listen("Google Meet");
    const tab = await browser.open(MEET);
    await talk(tab, "lan", 1500);
    expect(log.events()).toEqual([]);
    browser.installHost();
    await log.people(...ALL);
    await talk(tab, "duy", 1500);
    await until(() => log.heard().includes("Duy Tran"), 3000, "speech after the app came");
    await tab.close();
    await until(() => browser.messages().at(-1).kind === "closed", 3000, "the host to end with its tab");
  }, 30000);

  test("an update reloads the extension, which goes back into the open call", async () => {
    const log = listen("Google Meet");
    const tab = await browser.open(MEET);
    await log.people(...ALL);
    browser.update("1.2.1");
    // The next connection to the app tells the extension.
    const second = await browser.open(TEAMS);
    await until(() => log.events().some((m) => m.version === "1.2.1"), 15000, "the reloaded extension in the open Meet tab");
    await tab.front();
    await talk(tab, "lan", 1500);
    await until(() => log.heard().includes("Lan Anh"), 4000, "speech after the reload");
    // One copy of the script reports the call, not two.
    const from = browser.messages().length;
    await Bun.sleep(5600);
    expect(browser.messages(from).filter((m) => m.service === "Google Meet" && m.kind === "call").length).toBeLessThanOrEqual(2);
    await tab.close();
    await second.close();
  }, 40000);
});
