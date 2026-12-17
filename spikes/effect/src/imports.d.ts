// Repo files embedded at build time (bun build --compile keeps them in the binary).
declare module "*.sql" {
  const text: string
  export default text
}
