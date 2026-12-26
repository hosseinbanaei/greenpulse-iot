// Migration files are bundled as text; see options.mjs.
declare module "*.sql" {
  const sql: string;
  export default sql;
}
