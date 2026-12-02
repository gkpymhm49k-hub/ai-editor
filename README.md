# AI Editor

Primeira implementação nativa para iPadOS 18 ou posterior. O aplicativo foi projetado para ler vídeos MP4 e MOV de uma pasta autorizada no app Arquivos, analisar quadros localmente e montar um MP4 com o áudio ambiente disponível. A compilação e os testes com hardware Apple estão descritos abaixo.

## Executar no iPad

1. Abra `AIEditor.xcodeproj` no Xcode 16 ou posterior em um Mac.
2. No alvo **AI Editor**, abra **Signing & Capabilities**, selecione sua equipe e configure um identificador de pacote disponível na sua conta Apple.
3. Selecione o iPad como destino do esquema **AI Editor** e execute pelo botão **Run**.
4. Conecte o SSD, abra o aplicativo e toque em **Selecionar pasta**. Escolha a localização do SSD pelo app Arquivos.
5. Defina a duração, o estilo e a saída. Toque em **Editar automaticamente**.
6. Em **Melhores cenas**, exclua ou reinclua trechos e gere outra montagem. Em **Timeline**, confira os tempos de origem. Em **Exportação**, reproduza o resultado e use **Exportar MP4** para salvar no local desejado.

A aplicação mantém um projeto automático no armazenamento do app e salva a análise por arquivo concluído. Ao retomar, verifica tamanho e data de modificação antes de reutilizar a análise. A pausa cancela o trabalho ativo. O arquivo em análise ou a renderização são reiniciados na retomada. Se a autorização da pasta expirar, selecione a pasta novamente.

O aplicativo abre os originais para leitura e usa quadros reduzidos durante a análise. A renderização usa o armazenamento temporário interno. Reserve espaço para o MP4 completo e salve uma cópia pelo menu de exportação para conservar o resultado.

## Verificação

```sh
swift test
xcodebuild -project AIEditor.xcodeproj -scheme 'AI Editor' \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

O primeiro comando executa os testes unitários do planejador. O segundo exige um Mac com Xcode e SDK iOS. A configuração em `.github/workflows/verify.yml` automatiza ambos em um executor macOS quando o projeto estiver no GitHub.

- [Decisões técnicas e limites](docs/arquitetura.md)
- [Roteiro de testes no iPad e nas câmeras](docs/validacao.md)
