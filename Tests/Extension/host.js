// Stands in for Quorum's native messaging host: says which version the "app" carries, and writes down every message.
import { appendFileSync, readFileSync } from "node:fs";

const [log, versionFile] = [process.env.QUORUM_LOG, process.env.QUORUM_VERSION];
const write = (message) => appendFileSync(log, JSON.stringify({ host: process.pid, ...message }) + "\n");

const hello = Buffer.from(JSON.stringify({ kind: "hello", version: readFileSync(versionFile, "utf8") }));
const size = Buffer.alloc(4);
size.writeUInt32LE(hello.length);
process.stdout.write(Buffer.concat([size, hello]));

let buffer = Buffer.alloc(0);
for await (const chunk of Bun.stdin.stream()) {
  buffer = Buffer.concat([buffer, chunk]);
  while (buffer.length >= 4 && buffer.length >= 4 + buffer.readUInt32LE(0)) {
    write(JSON.parse(buffer.subarray(4, 4 + buffer.readUInt32LE(0))));
    buffer = buffer.subarray(4 + buffer.readUInt32LE(0));
  }
}
write({ kind: "closed" });
