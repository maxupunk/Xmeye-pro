# Plano: descompilação e estudo do XMEye+Pro 1.5.1 (somente análise)

> **Escopo:** extrair, descompilar e documentar o app para servir de **referência de estudo** na criação de um app próprio com telas e fluxos equivalentes.
> **Fora do escopo:** modificar, recompilar, reassinar ou redistribuir o APK original.

> [!IMPORTANT]
> Siga as fases na ordem, sem parar entre elas. Só interrompa por bloqueio real (download falhou, ferramenta incompatível, app protegido/empacotado). No final, entregue `docs/RELATORIO_FINAL.md`.

---

## 1. Decisões alinhadas com o usuário

| Tema | Decisão |
|---|---|
| Saída de código | Java (jadx) + smali/recursos (apktool) + projeto Gradle exportado (só para leitura) |
| Desofuscação | Automática do jadx + mapa manual das classes principais |
| Libs nativas | Análise profunda com Ghidra headless das `.so` principais |
| Ferramentas | Portáteis, em `tools/` dentro do projeto |
| Versionamento | git, com um commit por fase |
| Execução | Contínua, com relatório no final |
| SO / shell | Windows + PowerShell (o nome do arquivo tem espaços, `+` e parênteses: **sempre use aspas**) |

---

## 2. Estrutura de pastas esperada

```
Xmeye pro/
├─ XMEye+Pro_1.5.1(G)_APKPure.xapk   # ORIGINAL — nunca alterar
├─ tools/                             # JDK, jadx, apktool, APKEditor, Ghidra (no .gitignore)
├─ work/
│  ├─ xapk/                           # conteúdo extraído do XAPK
│  └─ merged.apk                      # splits unidos (só para análise)
├─ decompiled/
│  ├─ jadx/                           # Java + resources
│  ├─ jadx-gradle/                    # export Gradle (só leitura)
│  ├─ apktool/                        # smali + res decodificados
│  └─ native/<abi>/<lib>/             # saída do Ghidra (C pseudo-código, símbolos, strings)
└─ docs/                              # documentação gerada (seção 5)
```

`.gitignore`: `tools/`, `work/`, `*.apk`, `*.xapk`, `*.gpr`, `*.rep/`.

---

## 3. Ferramentas (fase 0)

Antes de baixar qualquer coisa, verifique o que já existe (`java -version`, `where.exe jadx`). Baixe só das fontes oficiais (GitHub releases / site oficial) e registre versão e SHA-256 em `docs/FERRAMENTAS.md`.

| Ferramenta | Uso | Fonte |
|---|---|---|
| JDK 21 (Temurin, zip portátil) | Requisito das demais | adoptium.net |
| jadx (última release) | Descompilar para Java, exportar Gradle | github.com/skylot/jadx |
| apktool (última release) | smali + recursos decodificados | apktool.org |
| APKEditor | Unir os splits do XAPK | github.com/REAndroid/APKEditor |
| Ghidra (última release) | Análise das `.so` | github.com/NationalSecurityAgency/ghidra |

Configure o `JAVA_HOME` **apenas na sessão** do comando (não altere variáveis globais do sistema).

---

## 4. Fases de execução

### Fase 1: extração do XAPK
1. Calcule o SHA-256 do `.xapk` original e anote.
2. Copie para `work/input.xapk` (nome simples) e extraia com `Expand-Archive` (XAPK é um zip).
3. Leia o `manifest.json`: package name, versionCode, lista de splits (base, ABI, densidade, idioma).
4. Commit: `chore: estrutura inicial e extração do xapk`.

### Fase 2: unir os splits (só para análise)
- `java -jar tools/APKEditor.jar m -i work/xapk -o work/merged.apk`
- Se falhar, faça a análise com o `base.apk` + o split da ABI separadamente.

### Fase 3: descompilação
1. **jadx (Java):**
   `jadx --deobf --deobf-use-sourcename --show-bad-code --rename-flags valid,printable -d decompiled/jadx work/merged.apk`
2. **jadx (Gradle):** `jadx --export-gradle --deobf -d decompiled/jadx-gradle work/merged.apk`
3. **apktool:** `apktool d -f -o decompiled/apktool work/merged.apk`
4. Verifique se o app está empacotado/protegido (ex.: `libjiagu*.so`, `libsecexe.so`, `libDexHelper.so`, classe `Application` stub com pouco código). Se estiver, **pare e relate** (não tente desempacotar).
5. Commit: `feat: código descompilado (jadx + apktool)`.

### Fase 4: análise do código Java
Gere a documentação a partir de `decompiled/jadx`:
1. **AndroidManifest:** todas as Activities, Services, Receivers, Providers, permissões e qual Activity é o launcher.
2. **Mapa de telas:** para cada Activity/Fragment, liste o layout XML usado, a navegação (de onde vem / para onde vai) e a responsabilidade.
3. **Fluxos principais:** splash → login (Conta, Local, Login Direto) → lista de dispositivos → ao vivo → playback → configurações do dispositivo.
4. **SDK do fabricante:** localize a camada que conversa com o DVR/NVR (provavelmente FunSDK da Xiongmai, `com.lib.*` e `libFunSDK.so`; **confirme, não presuma**). Documente a API Java ↔ JNI (métodos `native`, callbacks, códigos de mensagem).
5. **Mapa de classes desofuscadas:** tabela `nome ofuscado → nome sugerido → responsabilidade` para as ~50 classes mais relevantes.
6. **SDKs de terceiros:** liste (analytics, ads, push, login social) só como inventário.

### Fase 5: análise das libs nativas (Ghidra headless)
1. Escolha a ABI `arm64-v8a` (se não houver, use `armeabi-v7a`).
2. Priorize as libs ligadas ao dispositivo/vídeo (SDK de rede, decodificação, P2P). Ignore as libs genéricas conhecidas (ffmpeg, openssl, etc.) e apenas identifique a versão.
3. Rode `analyzeHeadless` com um script de pós-análise que exporte:
   - funções `Java_*` e as registradas via `RegisterNatives`;
   - pseudo-código C das funções exportadas e das chamadas por elas (1 a 2 níveis);
   - strings relevantes (comandos, portas, URLs, nomes de mensagens JSON).
4. Saída em `decompiled/native/<abi>/<lib>/`.
5. Commit: `feat: análise nativa (ghidra)`.

### Fase 6: documentação de recursos e UI (base para o app novo)
- Liste layouts, cores, dimensões, estilos/tema, strings (com os idiomas disponíveis) e a navegação.
- Descreva cada tela de forma **funcional** (componentes, estados, ações) para reimplementação.

> [!WARNING]
> Ícones, imagens, logotipos, a marca "XMEye" e o código descompilado são do fabricante. Use o material como **referência de estudo**. No app novo, recrie layouts e código e use assets e marca próprios.

---

## 5. Entregáveis (`docs/`)

| Arquivo | Conteúdo |
|---|---|
| `FERRAMENTAS.md` | Versões, fontes e hashes das ferramentas usadas |
| `ARQUITETURA.md` | Visão geral, camadas, diagrama mermaid dos módulos |
| `TELAS.md` | Mapa de telas, layouts, navegação (diagrama mermaid) |
| `FLUXOS.md` | Login local / direto, adicionar dispositivo, ao vivo, playback |
| `CLASS_MAP.md` | Mapa de classes desofuscadas |
| `SDK_DISPOSITIVO.md` | API Java ↔ JNI, mensagens, callbacks, códigos de erro |
| `PROTOCOLO.md` | O que foi possível inferir do protocolo de comunicação com o DVR/NVR (portas, formato, comandos) |
| `NATIVE.md` | Resumo da análise das `.so` |
| `TERCEIROS.md` | Inventário de SDKs de terceiros |
| `RELATORIO_FINAL.md` | Resumo, pendências, limitações, próximos passos para o app novo |

---

## 6. Critérios de aceite
- [ ] `.xapk` original intacto (o SHA-256 bate com o da fase 1).
- [ ] `decompiled/jadx` e `decompiled/apktool` gerados e abrindo sem erro.
- [ ] Projeto Gradle exportado abre no Android Studio para leitura/navegação.
- [ ] Análise Ghidra das libs principais exportada.
- [ ] Todos os arquivos da seção 5 criados e com conteúdo real (sem placeholder).
- [ ] Histórico git com um commit por fase.

## 7. Quando parar e perguntar
- O app está empacotado/protegido.
- Uma ferramenta não roda no ambiente, mesmo depois de trocar de versão.
- Algum download oficial falhou ou o hash não confere.

## 8. Regras para o agente
- Nunca altere o `.xapk` original.
- Não recompile, não reassine e não instale versões modificadas: o escopo é só análise.
- Use aspas em todos os caminhos no PowerShell.
- Envolva downloads e extrações em `try/catch` e registre os erros no relatório.
- Seja factual: marque como **hipótese** tudo o que não foi confirmado no código.
