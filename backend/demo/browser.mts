// Entry point of the bundle the web app loads; see app/lib/src/demo_api_web.dart.
import { startBackend } from "./backend.mts";

const backend = startBackend({ locateFile: (file) => new URL(file, document.baseURI).href });

(globalThis as any).greenpulseDemo = {
  async call(method: string, path: string, token: string | null, body: string | null) {
    const { status, body: text } = await (await backend).request(method, path, token, body).response;
    return JSON.stringify({ status, body: text });
  },
  /** Returns a function that closes the stream. */
  async events(token: string | null, onChunk: (chunk: string) => void, onEnd: () => void) {
    const stream = (await backend).request("GET", "/events", token, null, onChunk);
    if ((await stream.response).status !== 200) onEnd();
    return stream.close;
  },
};
