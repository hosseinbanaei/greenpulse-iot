// Only the static file server uses these, and the demo is served by the web host.
const unused = () => {
  throw new Error("not available in the browser demo");
};
export const createReadStream = unused, stat = unused, pipeline = unused, createGzip = unused, join = unused, resolve = unused, extname = unused;
export const sep = "/";

/** api.mts hands its request handler to createServer; the demo calls it directly. */
export const createServer = (handler: unknown) => ({ handler });
