import router from "../router/index.ts";

const backend = import.meta.env.VITE_APP_BACKEND;

async function authorize(code: string, provider: string) {
  let backendUrl: string;
  if (provider === "github") {
    backendUrl = `${backend}/auth/github`;
  } else if (provider === "gitlab") {
    backendUrl = `${backend}/auth/gitlab`;
  } else {
    console.error("Unsupported authentication provider");
    return;
  }

  const rootUrl = new URL(backendUrl);
  if (code !== undefined) {
    const resp = await fetch(rootUrl.toString(), {
      method: "POST",
      headers: {
        "Accept": "application/json",
      },
      body: code,
    });
    const status = await resp.text();
    if (status === "not authorized") {
      alert("Invalid Credentials");
      router.push("/login");
    } else {
      localStorage.setItem("JWTUser", status);
      router.push("/");
    }
  }
}

async function check_jwt(token: string, provider: string) {
  const rootUrl = new URL(`${backend}/auth/jwt`);
  if (token) {
    const resp = await fetch(rootUrl.toString(), {
      method: "POST",
      headers: {
        "Accept": "application/json",
      },
      body: JSON.stringify({
        "jwt_token": token,
        "provider": provider,
      }),
    });
    const data = await resp.json();
    localStorage.setItem("apiKey" , data.apiKey)
    if (data.user !== "not verified") {
      return data.user;
    } else return "";
  } else return "";
}

export { authorize, check_jwt };
