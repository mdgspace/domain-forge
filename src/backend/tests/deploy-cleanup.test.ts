import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { fromFileUrl } from "https://deno.land/std@0.224.0/path/mod.ts";

const deployScript = fromFileUrl(new URL("../shell_scripts/container.sh", import.meta.url));

for (const failure of ["build", "remove", "touch", "reload", "none"]) {
  Deno.test(`deployment route cleanup after ${failure}`, async () => {
    const cwd = await Deno.makeTempDir();
    try {
      const result = await new Deno.Command("bash", {
        cwd,
        args: ["-c", `
          git() { mkdir -p "$3"; }
          ss() { :; }
          sudo() {
            printf '%s\\n' "$*" >> "$TRACE_FILE"
            case "$1 $2" in
              'test -e') [ "$FAILURE" = remove ] ;;
              'test -L') return 1 ;;
              'docker rm') [ "$FAILURE" != remove ] ;;
              'docker build') [ "$FAILURE" != build ] ;;
              'docker ps') echo test-app ;;
              'docker image') echo '8080/tcp ' ;;
              'touch /etc/nginx/sites-available/test-app.conf') [ "$FAILURE" != touch ] ;;
              'tee /etc/nginx/sites-available/test-app.conf') cat > /dev/null ;;
              'systemctl reload')
                [ "$FAILURE" != reload ] ||
                  [ "$(grep -c 'systemctl reload' "$TRACE_FILE")" -gt 1 ] ;;
            esac
          }
          source "$1" -d test-app https://example.org/app.git 8080 512m owner
        `, "test", deployScript],
        env: { FAILURE: failure, TRACE_FILE: `${cwd}/trace` },
        stdout: "piped",
        stderr: "piped",
      }).output();
      assertEquals(result.code, failure === "none" ? 0 : 1);
      const trace = await Deno.readTextFile(`${cwd}/trace`);
      const removedRoute = trace.includes("rm -f /etc/nginx/sites-available/test-app.conf");
      assertEquals(removedRoute, failure === "touch" || failure === "reload");
      if (removedRoute) {
        assertStringIncludes(trace, "nginx -t");
        assertStringIncludes(trace, "systemctl reload nginx");
      }
      if (failure === "remove") {
        assertStringIncludes(trace, "ln -sf /etc/nginx/sites-available/test-app.conf /etc/nginx/sites-enabled/test-app.conf");
        assertEquals(trace.includes("docker run"), false);
      }
      const status = await Deno.readTextFile(`${cwd}/status/test-app.status`);
      assertEquals(status.trim(), failure === "none" ? "READY" : "FAILED");
    } finally {
      await Deno.remove(cwd, { recursive: true });
    }
  });
}
