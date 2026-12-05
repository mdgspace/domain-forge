import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { fromFileUrl } from "https://deno.land/std@0.224.0/path/mod.ts";

const deployScript = fromFileUrl(new URL("../shell_scripts/container.sh", import.meta.url));

Deno.test("deployment skips a free port reserved by a saved nginx route", async () => {
  const cwd = await Deno.makeTempDir();
  try {
    const result = await new Deno.Command("bash", {
      cwd,
      args: ["-c", `
        git() { mkdir -p "$3"; }
        ss() { :; }
        sudo() {
          printf '%s\\n' "$*" >> "$TRACE_FILE"
          case "$1" in
            grep) printf 'http://localhost:8010\\nhttp://127.0.0.1:8011\\n' ;;
            test) [ "$2" = -d ] ;;
            tee) cat > /dev/null ;;
          esac
        }
        source "$1" -d route-test https://example.org/app.git 80 64m tester
      `, "test", deployScript],
      env: { TRACE_FILE: `${cwd}/trace` },
      stdout: "piped",
      stderr: "piped",
    }).output();
    assertEquals(result.code, 0);
    const trace = await Deno.readTextFile(`${cwd}/trace`);
    assertStringIncludes(trace, "127.0.0.1:8012:80");
  } finally {
    await Deno.remove(cwd, { recursive: true });
  }
});

for (const script of ["stop.sh", "delete.sh"]) {
  Deno.test(`${script} reloads nginx before releasing the container port`, async () => {
    const result = await new Deno.Command("bash", {
      args: ["-c", `
        sudo() {
          printf '%s\\n' "$*"
          if [ "$1 $2" = 'docker ps' ]; then printf 'route-test\\n'; fi
        }
        source "$1" route-test
      `, "test", fromFileUrl(new URL(`../shell_scripts/${script}`, import.meta.url))],
      stdout: "piped",
      stderr: "piped",
    }).output();
    assertEquals(result.code, 0);
    const output = new TextDecoder().decode(result.stdout);
    const reload = output.indexOf("systemctl reload nginx");
    const stop = output.indexOf("docker stop");
    assertEquals(reload >= 0 && reload < stop, true);
  });
}

for (const script of ["stop.sh"]) {
  Deno.test(`${script} keeps the container running if nginx reload fails`, async () => {
    const result = await new Deno.Command("bash", {
      args: ["-c", `
        sudo() {
          printf '%s\\n' "$*"
          [ "$1" != systemctl ]
        }
        source "$1" route-test
      `, "test", fromFileUrl(new URL(`../shell_scripts/${script}`, import.meta.url))],
      stdout: "piped",
      stderr: "piped",
    }).output();
    assertEquals(result.code, 1);
    assertEquals(new TextDecoder().decode(result.stdout).includes("docker stop"), false);
  });
}

Deno.test("deleting a PORT mapping removes its saved route without a Docker container", async () => {
  const result = await new Deno.Command("bash", {
    args: ["-c", `
      sudo() {
        if [ "$1" = docker ]; then
          if [ "$2" = ps ] || [ "$2 $3" = "image ls" ]; then return 0; fi
          return 1
        fi
        printf '%s\\n' "$*"
      }
      source "$1" route-test
    `, "test", fromFileUrl(new URL("../shell_scripts/delete.sh", import.meta.url))],
    stdout: "piped",
    stderr: "piped",
  }).output();
  assertEquals(result.code, 0);
  assertStringIncludes(new TextDecoder().decode(result.stdout), "/etc/nginx/sites-available/route-test.conf");
});
