# AI Editor — instruções para o Claude

- App nativo de iPad (Swift, SwiftUI). Núcleo testável em `Sources/EditorCore`; interface em `Sources/AIEditor`.
- Testes: `swift test`. Build do app: `xcodebuild` (só macOS/Xcode; roda no CI). O container Linux não tem SDK Apple.
- Contexto técnico: `docs/arquitetura.md` e `docs/validacao.md`. Leia sob demanda, não por padrão.
- Responder em português, direto, passo a passo.

## Economia de tokens — uso dos modelos

Config em `.claude/settings.json`: `model: opusplan`, `effortLevel: medium`, subagentes em Haiku.
Effort `high` só se o dono pedir ou se um bug persistir após 2 tentativas no Sonnet. Nunca `max` sem pedido.

- **OPUS**: planejamento, arquitetura, decisão difícil, bug complexo que o Sonnet não resolveu, revisão final.
- **SONNET**: padrão para implementar, corrigir, escrever testes e bugs normais.
- **HAIKU**: buscar/ler arquivos, resumir logs e textos longos, renomear, edições mecânicas.
- **NUNCA** Opus para grep, busca, leitura simples ou edição boba.
- Plano e aprovação antes de algo grande (funcionalidade nova ou mudança em 3 ou mais arquivos). Correção pequena vai direto.
- Subagentes (`.claude/agents/`): `scout`, `summarizer`, `test-runner`, `code-reviewer` (só antes de entregar uma versão).
