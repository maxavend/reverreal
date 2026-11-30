import { defineConfig } from "astro/config";
import react from "@astrojs/react";

export default defineConfig({
  site: "https://reverreal.maxavend.com",
  integrations: [react()],
  server: { host: "127.0.0.1", port: 4391 },
});
