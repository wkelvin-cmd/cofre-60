# Cofre 60 · 60 Minutos Escape Game

Enigma mobile em tela cheia para captar leads de WhatsApp. A pessoa se cadastra, aceita receber mensagens no WhatsApp (obrigatório para jogar), abre 3 cadeados que mudam a cada partida e ganha **uma surpresa**: o prêmio que estiver no ar (desconto, brinde ou outro), enviado para o WhatsApp para apresentar na recepção.

- **Jogo:** `index.html`
- **Configuração do prêmio (equipe):** `admin.html`, protegida por senha

- **Site:** dois arquivos, `index.html` e `admin.html` (HTML, CSS e JS, sem dependências). Funciona no GitHub Pages.
- **Editar o visual:** altere `dev/template.html` ou `dev/admin_template.html` e rode `python3 dev/build.py` (embute o logo e gera os dois arquivos).
- **Banco:** Supabase, schema `cofre60` (não exposto pela API). O site só acessa por funções RPC.
- **SQL:** `supabase/001_cofre60.sql`, `002_premios_configuraveis.sql`, `003_sem_idade_alterar_telefone.sql` e `004_qr_dinamico.sql` (já aplicados no projeto `edigkrrvaukjuvxfmiml`).

## Configurar o prêmio

Abra `.../cofre-60/admin.html` e entre com a senha da equipe.

- **Criar prêmio:** nome (o que aparece grande no fim do jogo), tipo, descrição, regras, validade em dias (vazio = sem validade) e como resgatar. A prévia mostra a tela do cofre aberto e a mensagem do WhatsApp.
- **Colocar no ar:** só um prêmio fica no ar por vez. Quem abre o cofre ganha o prêmio que estiver no ar naquele momento.
- **Fechar o cofre:** tira todos os prêmios do ar. A tela inicial mostra "O cofre está fechado no momento. Volte em breve." e o botão de jogar fica desativado.
- **Editar** muda só os próximos envios. Cada voucher guarda uma cópia do prêmio que a pessoa ganhou.
- **Duplicar** cria um prêmio novo a partir de um existente.
- **1 prêmio por número de WhatsApp em cada prêmio.** Quando um prêmio novo entra no ar, quem já ganhou o anterior pode ganhar o novo.
- Depois de 10 senhas erradas em 15 minutos, o acesso fica bloqueado por 15 minutos.

## Publicar no GitHub Pages

1. Settings → Pages → Source: **Deploy from a branch** → Branch `main`, pasta `/ (root)`.
2. O endereço fica `https://<usuario>.github.io/cofre-60/`.
3. Para usar um domínio do 60 (ex.: `cofre.60minutosescape.com`), coloque o domínio em Settings → Pages → Custom domain e crie um CNAME no DNS apontando para `<usuario>.github.io`.

Links com origem rastreada: `.../?utm_source=instagram&utm_medium=stories&utm_campaign=cofre60`. Os parâmetros `utm_*` e `origem` são salvos no cadastro.

## QR Code dinâmico

O QR Code aponta para um endereço fixo, que **nunca muda**:

`https://edigkrrvaukjuvxfmiml.supabase.co/functions/v1/qr/cofre60`

Esse endereço (função `qr` do Supabase, em `supabase/functions/qr/index.ts`) lê o destino em `cofre60.qr_links` e redireciona. Quando o jogo for para o domínio próprio, troque só o destino em `admin.html` → **QR Code do jogo**. O QR impresso continua funcionando.

- Cada leitura é contada (`cofre60.qr_leituras`) e o destino recebe `utm_source=qrcode&utm_campaign=cofre60`, então o cadastro registra que veio do QR.
- Arquivos para impressão em `qr/`: `cofre60-qr-logo.png` (com o logo), `cofre60-qr.png` e `cofre60-qr.svg` (vetor para gráfica).
- Para gerar um QR novo (ex.: um por unidade), crie a linha em `cofre60.qr_links` e rode `python3 dev/gerar_qr.py <slug>`.
- O endereço fixo depende do projeto do Supabase. Não apague nem troque o projeto, ou os QR impressos param de funcionar.

## Fluxo

1. Abertura: "Cofre 60 · Abra os 3 cadeados e ganhe uma surpresa do 60 Minutos Escape Game" → **Quero jogar**
2. Cadastro: nome, sobrenome, WhatsApp e aceite de WhatsApp (obrigatório). O servidor também recusa cadastro sem aceite.
3. Tela "Tem uma surpresa dentro do cofre": a pessoa confere o número e pode tocar em **Alterar número** antes de jogar (`cofre60_alterar_telefone`)
4. 3 cadeados sorteados (cifra, sequência, símbolos, código, direcional)
5. Cofre aberto → o prêmio é revelado → botão único **Receber meu prêmio no WhatsApp**
6. Confirmar ou corrigir o número
7. Voucher registrado com status `pendente` → a automação envia pelo WhatsApp

## Banco de dados

| Tabela | O que guarda |
|---|---|
| `cofre60.leads` | Cadastro, texto e versão do consentimento, data do aceite, origem, opt-out |
| `cofre60.partidas` | Cada cofre aberto: número do cofre, cadeados, tempo, dicas |
| `cofre60.premios` | Prêmios configurados; no máximo um `ativo` |
| `cofre60.vouchers` | Código, telefone, cópia do prêmio, validade, regras, status (`pendente`, `enviado`, `falhou`, `usado`, `cancelado`) |
| `cofre60.config` | Senha da tela de configuração (criptografada) e limite de correções de número |

Regras garantidas pelo banco:
- Cadastro só com aceite de WhatsApp.
- Voucher só depois de pelo menos uma partida registrada.
- **1 voucher ativo por número em cada prêmio.** Se o número já ganhou o prêmio que está no ar, o mesmo código é devolvido.
- Sem prêmio no ar, nenhum voucher é emitido.
- "Número errado" cancela o voucher não usado e permite enviar a outro número (máximo de 2 vezes por cadastro).
- Reenvio no máximo 1 vez por minuto.

### Funções

Públicas (chave publishable, usadas pelo site): `cofre60_premio_atual`, `cofre60_cadastrar`, `cofre60_alterar_telefone`, `cofre60_partida`, `cofre60_emitir_voucher`, `cofre60_reenviar_voucher`, `cofre60_numero_errado`.

Tela de configuração (exigem a senha da equipe): `cofre60_admin_entrar`, `cofre60_admin_listar`, `cofre60_admin_salvar_premio`, `cofre60_admin_ativar_premio`, `cofre60_admin_trocar_senha`.

Internas (só com a chave secreta `service_role`, nunca no site):

| Função | Para quê |
|---|---|
| `cofre60_vouchers_pendentes(p_limite)` | Lista vouchers a enviar (nome, telefone, código, prêmio, descrição, validade, regras, como resgatar) |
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

Texto sugerido para o modelo de mensagem (as variáveis vêm de `cofre60_vouchers_pendentes`):

```
🔓 Cofre aberto, {{1 nome}}!

Seu prêmio do Cofre 60 chegou:
🎁 *{{2 premio}}*
{{3 descricao}}
Código: *{{4 codigo}}*
{{5 validade + regras}}

{{6 instrucao_resgate}}
Bora escolher a missão? 👉 60minutosescape.com/missoes
```

## Pendências antes de divulgar

- Link da política de privacidade (`CONFIG.politicaUrl` no `index.html`).
- Regras, validade e unidades de cada prêmio aprovadas pela gestão.
- Validação jurídica do texto de consentimento.
- Recepção treinada para conferir e dar baixa no código.
