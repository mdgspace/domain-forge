/// <reference types="vite/client" />

// deno-lint-ignore-file ban-types no-explicit-any
// Vue component module declaration uses the standard Vite shim types.
declare module "*.vue" {
  import type { DefineComponent } from "vue";
  const component: DefineComponent<{}, {}, any>;
  export default component;
}
