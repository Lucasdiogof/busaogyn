# BusãoGyn 2.0 — Onboarding e planejador de viagens

Branch: `feat/onboarding-planner` (a partir da `main` local com `feat/ux-redesign` integrada). Sem push da `main`, sem deploy.

## 1. Onboarding

- Três telas (`features/onboarding/`): "Seu ônibus, em tempo real", "Descubra como chegar", "Sua cidade, seus caminhos". Ilustrações desenhadas em código (`CustomPainter`) com os tokens da marca; seguem tema claro/escuro.
- Controles: Pular (some na última), Próximo, Voltar (some na primeira), Começar, indicador de páginas com rótulo "Página X de 3". Animações desligadas com movimento reduzido. Rótulos encolhem com fonte grande.
- pt, en, es (ARB). Não pede localização.
- Persistência: `onboarding_completed_v1` em `SharedPreferences` (`OnboardingStore`). Só aparece na primeira abertura; sem armazenamento, uma vez por sessão. Sem store (testes) fica desligado.
- Rever: Ajustes › "Rever apresentação" (rota por cima do app; não altera o estado salvo). O mapa só é criado depois do onboarding, uma vez.
- O texto reflete a build: sem catálogo (produção) não cita planejador nem "perto de mim". `OnboardingPage.planner` fica `false` até o planejador existir em produção.
- QA visual (Web, 2026-12-12): 360×640 escuro e 430×932 claro; Começar, Pular, Rever e não reaparecer após recarregar. Nenhum teste nativo iOS foi feito.

## 2. Auditoria do planejador existente (reaproveitado)

Já existia (só com catálogo de desenvolvimento, ADR-0005): `TripPlanner` (grafo de sequências estimadas, até 2 baldeações, baldeação a pé ≤150 m em linha reta, confiança `reliable`/`estimated` com avisos), `TripPlannerController` + `TripPlannerPanel` (origem/destino por busca ou toque no mapa, inverter, salvar viagem, compartilhar), `NearbyController`, `LocationService`, bottom sheet e painel lateral. Eram só ponto→ponto, sem tarifa e sem critérios de ordenação.

## 3. Novo fluxo

- **Origem**: ponto (busca/mapa/salva) ou **minha localização**, só ao tocar o botão (`LocationService`, uma leitura, sem histórico). Permissão negada, bloqueada, serviço desligado, tempo esgotado e indisponível têm mensagem própria; a busca por ponto continua.
- **Destino**: ponto do catálogo (busca, mapa, salvo). Coordenada livre no mapa **não foi implementada**: o mapa só emite toque em ponto de ônibus (ver pendências).
- `planBetweenPoints` (`domain/point_trip.dart`): pontos cobertos pelo grafo a até 800 m (linha reta) de cada extremidade, até 4 por lado; roda `TripPlanner.plan` em cada par e junta, mantendo por linhas/variantes a de menor caminhada. Distâncias a pé são **sempre em linha reta**, rotuladas assim; nada de travessia/acesso inventado.
- Estados: mesmo lugar (<50 m), sem ponto perto da origem/destino, sem rota, busca truncada.

## 4. Critérios de ordenação (`PlanCriterion`)

Recomendada (confiança › baldeações › caminhada › distância), Menos baldeações, Menos caminhada (acesso + baldeação a pé + saída, linha reta), Menor distância (ônibus pelo trajeto + caminhada), Mais confiável. Cartões mostram, em texto, os critérios em que a alternativa vence (só com 2+ alternativas). **Não existe "mais rápida"**: não há duração confiável.

Cada cartão: linha/variante, sentido, embarque, desembarque, baldeações, nº de ônibus, km pelo trajeto, caminhada, tarifa, confiança e "Ver no mapa".

## 5. Tarifas (`features/fares/`, separado do roteamento)

Fontes lidas em 2026-12-12 (nenhuma informa data de vigência; o app mostra "conferidas em"):
- https://bilheteunico.rmtcgoiania.com.br/ — R$ 4,30; até 4 integrações após o 1º embarque em 2h30; benefício só para o Cartão Bilhete Único (ex-Cartão Fácil); integração só entre ônibus diferentes.
- https://meiatarifa.rmtcgoiania.com.br/ — R$ 2,15 nas alimentadoras de 10 terminais (61 linhas, em `FareRules`); para seguir viagem, mais R$ 2,15 no terminal (total R$ 4,30). Elegibilidade por categoria de usuário: não consta na página.
- https://sistemabrt.rmtcgoiania.com.br/ — BRT R$ 4,30, mesmas regras; pagamento com Bilhete Único, Sitpass Eventual ou cartão por aproximação.
- https://www.sitpass.com.br/paravoce/bilheteunico — respondeu 403; **não lida**.

Regras de `estimateFare(linhas, meio)`:
- Bilhete Único, 1 ônibus: R$ 4,30 (alimentadora: R$ 2,15). 2–5 ônibus: R$ 4,30 no total, **condicionado** a 2h30 (a duração é desconhecida, então a condição sempre aparece). Alimentadora no 1º ônibus mostra a nota do complemento no terminal.
- Alimentadora depois do 1º ônibus, ou mais de 5 ônibus: **indeterminado** ("confirmar com a RMTC").
- Cartão por aproximação, Sitpass Eventual, outro: integração gratuita não documentada → **faixa** de R$ 4,30 ao pior caso (n × R$ 4,30), com aviso.
- Limites: sem data de vigência oficial; QR code, dinheiro a bordo, Sitpass Eventual com integração, linhas metropolitanas/especiais/aeroporto e linhas da CMTC não constam nas páginas lidas. Não há cobrança, recarga nem venda.

## 6. Tempo de viagem — não estimado

Um tempo total exige espera + trechos + baldeações + caminhada, com dados medidos e vigentes. Hoje: a previsão da API é só a chegada ao primeiro ponto; os quadros de horário não têm vigência confirmada; não há histórico de tempos entre pontos (e coletar trajetórias exigiria justificativa e controles de privacidade); a caminhada só tem distância em linha reta; não há perfil por dia/horário. `domain/trip_duration.dart` define a interface e o único estimador, que devolve `TripDurationUnavailable` com essas lacunas. A UI mantém o aviso "sem tempo de viagem". Nenhuma estimativa experimental foi criada.

## 7. Dados CMTC e ambientes

Planejador e catálogo continuam só com catálogo de desenvolvimento (`runBusaoGyn(devCatalogJson)`, recusado em release). A lista de linhas Meia Tarifa vem de página pública da RMTC (proveniência acima) e não autoriza redistribuir o catálogo CMTC. `scripts/check-no-official-catalog.sh` e `check-bundle-secrets.sh` rodam no build web.

## 8. Testes

`test/features/onboarding` (persistência, pular/próximo/voltar/começar, rever, idiomas, semântica, movimento reduzido, fonte grande, mapa criado uma vez), `test/features/fares` (comum, Meia Tarifa, integrações, limite, meios sem benefício, indeterminado), `test/features/catalog/point_trip_test.dart` (mesmo lugar, sem ponto, direta, baldeação, ordenação, sem rota), `trip_duration_test.dart`, e na UI do planejador: minha localização, permissão negada, tarifa e meio de pagamento. Suíte completa: ver checkpoint.

## 9. Pendências

- Destino por coordenada livre no mapa (exige evento de toque em qualquer ponto na superfície MapLibre, sem recriá-la) e pinos de origem/destino no mapa.
- Rotas "mais rápidas": dependem de GTFS/horários vigentes licenciados e de tempos observados.
- Confirmar com a RMTC: vigência da tarifa, elegibilidade da Meia Tarifa, integração com Sitpass Eventual/cartão bancário, mistura de alimentadora e linha integral fora do terminal.
- Liberar o planejador em produção só com licença do catálogo CMTC; então ligar `OnboardingPage.planner`.
- iOS: compilar pelo CI (não houve build local). Pacote de screenshots da Etapa F: depois, com onboarding e planejador.

## Fechamento (2026-12-12)

### Tarifas (revisão contra fontes oficiais)
- Sem faixas: meios que não são o Cartão Bilhete Único (cartão bancário, Sitpass Eventual, outros) só têm **tarifa integral de referência** para 1 ônibus comum; com integração ou alimentadora o resultado é **"Valor a confirmar"** (a integração só está documentada para o Bilhete Único).
- Bilhete Único com 2+ ônibus: R$ 4,30 **condicionado** a todos os embarques em 2h30 do primeiro; como o app não conhece a duração, a condição é exibida junto do valor ("não garantido") e nunca dispensada.
- Alimentadora (Meia Tarifa R$ 2,15) + troca: só com troca em **terminal** (complemento pago lá); fora de terminal ou alimentadora após o 1º ônibus = "Valor a confirmar".
- Mais de 4 integrações: "Valor a confirmar". Fonte adicionada: sat.redemobconsorcio.com.br/paravoce/bilheteunico (sitpass.com.br respondeu 403). A lista de 61 alimentadoras pode estar defasada (rodapé 2025).
- Não encontrado nas fontes: o que ocorre fora do limite/janela, mesma linha repetida, cartão bancário, Sitpass Eventual, QR code, dinheiro.

### Distâncias em linha reta
- "Menos caminhada" virou **"Pontos mais próximos"**; textos dizem "~X m em linha reta … o caminho a pé pode ser maior"; aviso quando acesso/saída > 400 m. Nenhum caminho de pedestre é desenhado nem se afirma travessia segura. Barreiras (avenidas, córregos) **não são detectadas**: não há dado; fica como limitação.

### Origem/destino
- Toque numa coordenada livre do mapa (callback `onMapPoint` no `TransitMap`, instância única do MapLibre preservada) define origem ou destino; marcadores próprios (`from`/`to`); inverter funciona com coordenadas; viagens salvas continuam só ponto→ponto. Sem geocodificação paga.

### Teste do teclado (causa)
- `_fieldInput.onChanged` agenda `Future.delayed(250 ms)` para `ensureVisible`. Antes, o `pumpAndSettle` passava de 250 ms (6 quadros) e disparava o timer; hoje a digitação assenta em 2 quadros (a mudança vem do planejador de 94e4da7, que reduziu a animação), deixando o timer pendente. O `pump(300 ms)` é legítimo (consome o timer real), não mascara corrida.

### Verificação
- SDK **Flutter 3.50.1** obrigatório (`/c/dev/personal-flutter/env.sh`); o do PATH (3.47.4) gera `pubspec.lock` errado e quebrou o CI do `d5e6f68`.
- format/analyze limpos; 678 testes OK (3 ignorados); Web, APK e AAB release compilam; verificadores CMTC negativos OK e positivo (canário) detecta. Harness sintético local em `app/dev_catalog/` (gitignored).

## Auditoria visual do planejador e rede de QA fictícia (2026-12-12)

### Alvo mínimo do iOS
MapLibre iOS 7.0.0 (via `maplibre_gl` 0.28.0) exige iOS ≥ 15.5. Alinhado em `Podfile` (plataforma e pós-instalação), nas três configurações de `IPHONEOS_DEPLOYMENT_TARGET` do `project.pbxproj` e em `MinimumOSVersion` do `AppFrameworkInfo.plist`. CI do push `7af3309`: `flutter`, `build-android-web` e `build-ios` verdes.

### Rede de QA 100% fictícia
`test/support/qa_network.dart` (versionado) gera um catálogo com nomes, códigos e linhas inventados (não é dado da CMTC): direta (011, 033), baldeação em terminal (011+044), baldeação a pé (011+055) e alimentadora + terminal (032+011). `test/features/catalog/qa_network_test.dart` garante que a rede gera cada cenário. Harness local `app/dev_catalog/main.dart` (gitignored): `flutter build web --profile -t dev_catalog/main.dart -o build/web_dev`.

### Estados auditados (Web, navegador embutido, rede fictícia)
| Estado | Claro | Escuro |
|---|---|---|
| Painel lateral desktop 1280×800 (direta, baldeação, tarifa, "Valor a confirmar", origem por toque livre, aviso de distância) | sim | sim |
| Celular 390×844 (intermediário, recolhido, expandido, cartão de resultado) | sim | sim |
| Tablet 768×1024 (painel lateral, baldeação) | — | sim |
| Sem rota / localização bloqueada | — | sim |
| Origem por localização com sucesso | só em teste de widget (o navegador embutido nega a permissão) | |

Problemas corrigidos: opções de ordenação e pagamento empilhavam em várias linhas e empurravam os resultados para fora do painel intermediário (agora uma linha rolável); a dica de abertura ocupava 3 linhas com resultados na tela (some); "~0 m em linha reta" em viagens ponto a ponto (some); "1 paradas" (plural ICU); nota de linha reta só aparece quando há ponto livre.

### Origem/destino por toque (regressão)
`planejador: origem e destino por toque livre no mapa` (fora do modo de escolha o toque não faz nada; marcadores `from`/`to`; sem caminho a pé; inverter; limpar e escolher ponto de ônibus). Limite: o desempate entre toque num ponto da rede e toque livre usa um atraso de 80 ms no `TransitMap` e só é exercitável com o MapLibre real (não coberto por teste automatizado).

### Pendente
ZIP final de screenshots: não gerado (falta tablet claro, origem por localização com sucesso e a rede real).
