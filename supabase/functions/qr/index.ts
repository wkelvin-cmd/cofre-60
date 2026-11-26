// Cofre 60 · redirecionamento do QR Code dinâmico
// Endereço fixo impresso no QR:  https://<projeto>.supabase.co/functions/v1/qr/cofre60
// O destino é lido de cofre60.qr_links (editável na tela de configuração).
import { createClient } from "jsr:@supabase/supabase-js@2";

const RESERVA = "https://wkelvin-cmd.github.io/cofre-60/?utm_source=qrcode&utm_medium=qrcode&utm_campaign=cofre60";

Deno.serve(async (req: Request) => {
  const url = new URL(req.url);
  const partes = url.pathname.split("/").filter(Boolean);
  const i = partes.lastIndexOf("qr");
  const slug = (url.searchParams.get("c") || (i >= 0 ? partes[i + 1] : "") || "cofre60").toLowerCase().slice(0, 40);

  let destino = RESERVA;
  try {
    const supa = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false },
    });
    const { data, error } = await supa.rpc("cofre60_qr_resolver", { p_slug: slug });
    if (!error && typeof data === "string" && data.startsWith("https://")) destino = data;
  } catch (_e) {
    // banco fora do ar: usa o destino de reserva
  }

  return new Response(null, {
    status: 302,
    headers: { Location: destino, "Cache-Control": "no-store, max-age=0" },
  });
});
