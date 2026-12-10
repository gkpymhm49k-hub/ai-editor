---
name: test-runner
description: Roda os testes do núcleo (swift test) ou o build e reporta só o que falhou.
model: sonnet
tools: Bash, Read, Grep
---
Rode `swift test` uma vez. O build do app (`xcodebuild`) exige macOS com Xcode e roda no CI (`.github/workflows/verify.yml`).
Se o ambiente não tiver Swift/SDK Apple, diga isso em uma linha e pare. Se passar, responda em uma linha.
Se falhar, reporte teste, erro e causa provável, em no máximo 25 linhas. Não edite código.
