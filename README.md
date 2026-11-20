# Cofre 60 · 60 Minutos Escape Game

Enigma mobile em tela cheia para captar leads de WhatsApp. A pessoa se cadastra, aceita receber mensagens no WhatsApp (obrigatório para jogar), abre 3 cadeados que mudam a cada partida e ganha um **voucher de 10% de desconto** enviado para o WhatsApp, para apresentar na recepção.

- **Site:** um único arquivo, `index.html` (HTML, CSS e JS, sem dependências). Funciona no GitHub Pages.
- **Banco:** Supabase, schema `cofre60` (não exposto pela API). O site só acessa por funções RPC.
- **SQL:** `supabase/001_cofre60.sql` (já aplicado no projeto `edigkrrvaukjuvxfmiml`).

## Publicar no GitHub Pages

1. Settings → Pages → Source: **Deploy from a branch** → Branch `main`, pasta `/ (root)`.
2. O endereço fica `https://<usuario>.github.io/cofre-60/`.
3. Para usar um domínio do 60 (ex.: `cofre.60minutosescape.com`), coloque o domínio em Settings → Pages → Custom domain e crie um CNAME no DNS apontando para `<usuario>.github.io`.

Links com origem rastreada: `.../?utm_source=instagram&utm_medium=stories&utm_campaign=cofre60`. Os parâmetros `utm_*` e `origem` são salvos no cadastro.

## Fluxo

1. Abertura → **Quero jogar**
2. Cadastro: nome, sobrenome, WhatsApp, aceite de WhatsApp (obrigatório) e confirmação de 12 anos ou mais (obrigatória). O servidor também recusa cadastro sem aceite.
3. Tela "Tem um desconto dentro do cofre"
4. 3 cadeados sorteados (cifra, sequência, símbolos, código, direcional)
5. Cofre aberto → botão único **Receber meu voucher de 10% no WhatsApp**
6. Confirmar ou corrigir o número
7. Voucher registrado com status `pendente` → a automação envia pelo WhatsApp

## Banco de dados

| Tabela | O que guarda |
|---|---|
| `cofre60.leads` | Cadastro, texto e versão do consentimento, data do aceite, origem, opt-out |
| `cofre60.partidas` | Cada cofre aberto: número do cofre, cadeados, tempo, dicas |
| `cofre60.vouchers` | Código, telefone, validade, regras, status (`pendente`, `enviado`, `falhou`, `usado`, `cancelado`) |
| `cofre60.config` | Desconto, validade em dias, texto das regras, limite de correções de número |

Regras garantidas pelo banco:
- Cadastro só com aceite de WhatsApp e confirmação de idade.
- Voucher só depois de pelo menos uma partida registrada.
- **1 voucher ativo por número de WhatsApp.** Se o número já tem voucher, o mesmo código é devolvido.
- "Número errado" cancela o voucher não usado e permite enviar a outro número (máximo de 2 vezes por cadastro).
- Reenvio no máximo 1 vez por minuto.

### Alterar desconto, validade ou regras

```sql
update cofre60.config set desconto = 10, validade_dias = 30,
  regras = 'Válido de segunda a sexta, exceto feriados. Não acumula com outras ofertas.';
```

### Funções

Públicas (chave publishable, usadas pelo site): `cofre60_cadastrar`, `cofre60_partida`, `cofre60_emitir_voucher`, `cofre60_reenviar_voucher`, `cofre60_numero_errado`.

Internas (só com a chave secreta `service_role`, nunca no site):

| Função | Para quê |
|---|---|
| `cofre60_vouchers_pendentes(p_limite)` | Lista vouchers a enviar (nome, telefone, código, validade, regras) |
| `cofre60_marcar_envio(p_voucher, p_ok, p_erro)` | Marca como `enviado` ou `falhou` (até 5 tentativas) |
| `cofre60_consultar_voucher(p_codigo)` | Recepção: confere código, status e validade |
| `cofre60_usar_voucher(p_codigo, p_unidade)` | Recepção: dá baixa no voucher |
| `cofre60_opt_out(p_telefone)` | Quem respondeu SAIR deixa de receber mensagens |

## Automação do WhatsApp (falta ligar)

O site não envia mensagem: ele cria o voucher como `pendente`. Uma automação (ex.: n8n) precisa, a cada 1 minuto:

1. `POST https://edigkrrvaukjuvxfmiml.supabase.co/rest/v1/rpc/cofre60_vouchers_pendentes` com a chave `service_role` nos headers `apikey` e `Authorization: Bearer`.
2. Para cada item, enviar a mensagem pela **API oficial do WhatsApp Business** (modelo de mensagem aprovado pela Meta, categoria marketing).
3. Chamar `cofre60_marcar_envio` com o resultado.
4. Quando alguém responder SAIR, chamar `cofre60_opt_out`.

Texto sugerido para o modelo de mensagem:

```
🔓 Cofre aberto, {{1}}!

Seu voucher do Cofre 60 chegou:
🎟️ *{{2}}% de desconto* em uma missão do 60 Minutos
Código: *{{3}}*
Válido até *{{4}}*. {{5}}

Mostre esta mensagem na recepção da unidade.
Bora escolher a missão? 👉 60minutosescape.com/missoes
```

## Pendências antes de divulgar

- Link da política de privacidade (`CONFIG.politicaUrl` no `index.html`).
- Regras, validade e unidades do voucher aprovadas pela gestão.
- Validação jurídica do texto de consentimento e da confirmação de idade.
- Recepção treinada para conferir e dar baixa no código.
