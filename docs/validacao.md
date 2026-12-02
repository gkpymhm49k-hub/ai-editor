# Validação no iPad

A matriz a seguir é um roteiro de aceitação. Registre o firmware da câmera, a versão do iPadOS, o formato, codec, profundidade de bits, FPS e perfil de cor de cada arquivo realmente usado.

| Origem | Amostras de teste | Situação |
| --- | --- | --- |
| DJI Mini 5 Pro | Cenas planas em MP4/MOV conforme disponível, perfil normal e D-Log M | Pendente |
| DJI Air 3S | H.264/HEVC conforme disponível, 4K e tomadas equivalentes em ângulos diferentes | Pendente |
| DJI Osmo Action 5 Pro | Movimento intencional, baixa luz e clipes longos com áudio | Pendente |
| Insta360 X5 | MP4 plano exportado, horizontal e vertical | Pendente |
| iPhone 17 Pro | MOV vertical e horizontal, SDR e HDR, FPS misto | Pendente |

## Critérios

1. Autorize uma pasta com subpastas no SSD pelo app Arquivos. Inclua um arquivo corrompido e verifique se a biblioteca lista o erro e segue com as demais gravações.
2. Gere uma edição com gravações horizontais, verticais, silenciosas e com áudio. Confirme orientação, sincronismo, duração efetiva, cortes e notas. Repita com 16:9, 9:16, 1:1 e 2,39:1.
3. Execute um lote longo e pause durante a análise. Feche e reabra o aplicativo sem mudar a pasta. Confira a recomposição do projeto e o reaproveitamento dos arquivos terminados. Substitua um vídeo e confira a invalidação do seu checkpoint.
4. Pause durante a exportação, retire o SSD durante a análise e repita depois de reconectar. Confira a integridade dos originais por hash antes e após e procure saídas parciais.
5. Salve o MP4 em Arquivos e abra-o em outro reprodutor. Verifique dimensões, FPS, duração, codec e áudio. Meça tempo, temperatura e armazenamento com arquivos grandes no iPad Pro M5.
6. Para uma futura versão de intercâmbio, compare a duração dos cortes, o vínculo com os arquivos e a sincronização de áudio após importar no Resolve. Registre a versão da edição desktop ou iPad realmente testada.

Para cobrir H.264 e HEVC, 8 e 10 bits, Full HD e 4K e diferentes taxas de quadros, use amostras reais e arquivos sintéticos de referência. Verifique a saída separadamente em leitores externos.
