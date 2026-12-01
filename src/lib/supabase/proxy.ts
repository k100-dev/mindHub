import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";

export async function updateSession(request: NextRequest) {
  let response = NextResponse.next({ request });
  const privateRoute = request.nextUrl.pathname.startsWith("/app") || request.nextUrl.pathname.startsWith("/hub") || request.nextUrl.pathname.includes("/horarios") || request.nextUrl.pathname.startsWith("/api/");
  const protectedPage = /^\/(app|hub)(\/|$)/.test(request.nextUrl.pathname) || /^\/p\/[^/]+\/horarios(\/|$)/.test(request.nextUrl.pathname);
  if (privateRoute) response.headers.set("Cache-Control", "private, no-store");
  function redirectToLogin() {
    const destination = new URL("/entrar", request.url);
    destination.searchParams.set("next", request.nextUrl.pathname + request.nextUrl.search);
    const redirect = NextResponse.redirect(destination);
    response.cookies.getAll().forEach((cookie) => redirect.cookies.set(cookie));
    redirect.headers.set("Cache-Control", "private, no-store");
    return redirect;
  }
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (!url || !key) return protectedPage ? redirectToLogin() : response;

  const supabase = createServerClient(url, key, {
    cookies: {
      getAll: () => request.cookies.getAll(),
      setAll: (items) => {
        items.forEach(({ name, value }) => request.cookies.set(name, value));
        response = NextResponse.next({ request });
        if (privateRoute) response.headers.set("Cache-Control", "private, no-store");
        items.forEach(({ name, value, options }) =>
          response.cookies.set(name, value, options),
        );
      },
    },
  });

  const { data: { user } } = await supabase.auth.getUser();
  if (!user && protectedPage) return redirectToLogin();
  return response;
}
