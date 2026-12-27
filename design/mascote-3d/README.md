# Mascote em 3D: estudo de materiais

Seis materiais para o Notchy, para escolher um. Nada aqui entra no app: é um
estudo, e o app continua desenhando o mascote em 2D até a escolha ser feita.

| id | material |
| --- | --- |
| `fur` | pelo comprido |
| `velvet` | pelo curtinho |
| `felt` | feltro |
| `skin` | pele com penugem |
| `mochi` | mochi de arroz com farinha |
| `clay` | argila |

## Fotos (`render.swift`, `shader.metal`)

Um traçador de caminhos em Metal, sem dependências. O corpo é a superelipse do
`BotEngine` (expoente 2,7; 1,14 R por 0,88 R), e cada fio é uma curva de verdade.

```bash
swiftc -O design/mascote-3d/render.swift -o /tmp/mascote3d
/tmp/mascote3d --shader design/mascote-3d/shader.metal --style fur --w 3840 --h 2160 --spp 64 --exposure 1.3 --out design/mascote-3d/4k/fur.png
```

As de pelo levam uns 6 minutos em 4K num M3 Pro; `mochi`, `clay` e `skin` usaram
`--spp 200`. Usadas na página: `fur` com `--exposure 1.3`, `velvet` com `1.28`, o
resto no padrão. `4k/` fica fora do git (10 MB por foto).

## Ao vivo (`live/`)

`mochi3d.ts` é um único shader WebGL 2 que substitui só o corpo em
`BotEngine.draw`; piscar, olhar, pular, estados, selo e partículas continuam
vindo do motor do app. `ilha.html` é a ilha do app (`windows/site`) com ele,
`bicho.html` é um mascote grande, `folha.html` é a prova de contato.

```bash
cd windows && npm ci && npx vite --config ../design/mascote-3d/live/vite.config.ts
```

Ainda em 2D: gorros, roupas de Natal, os outros corpos, a saudação, a caixa de
correio, o copo de água e o mascote do Ato.

Duas armadilhas ao medir: a ilha para de desenhar quando nada se mexe (então
trocar o material sem `ensureRunning()` não aparece), e um painel de navegador
oculto segura o `requestAnimationFrame`. Confira `look.frames` junto com os qps.

## Página de aprovação (`pagina/`)

`bash design/mascote-3d/pagina/montar.sh <pasta>` compila a parte ao vivo,
converte as fotos em JPEG e deixa tudo pronto para publicar.
