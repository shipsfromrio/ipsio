# Ipsio

Grava aula e reunião no Mac **com o som**: tela, o áudio do computador e, no
modo reunião, a sua voz numa faixa separada. Começa e para pelo menu ao lado do
relógio, ou **sozinho, pela sua agenda**: toda reunião com link de Meet, Zoom,
Teams ou Webex é gravada do começo ao fim, com o nome dela no arquivo.

O nome vem de *ipsis verbis*: tal como foi dito.

*In English: [README.md](README.md).*

## O que ele resolve

O macOS não grava o próprio som. O atalho Shift+Cmd+5 e o QuickTime gravam a
tela muda, e você descobre no fim do dia. O Ipsio junta o que é preciso para
isso não acontecer, e confere enquanto grava:

| O que dá errado | Como aparece | O que o Ipsio faz |
|---|---|---|
| Gravar com Shift+Cmd+5 / QuickTime | 8 h de vídeo, 228 GB, zero áudio | grava pelo driver BlackHole |
| Trocar só a saída do sistema | o Zoom manda o som para o alto-falante que ELE escolheu (o Meet também); manhã inteira a -91 dB | o alto-falante dentro do Zoom/Teams/Meet é o dispositivo `Ipsio`; o medidor acusa em 90 s |
| Conferir "tem faixa de áudio" | a faixa existia, e estava muda | mede VOLUME, uma amostra por segundo, no mesmo ffmpeg que grava |
| A sua voz escondendo a faixa do computador muda | a mistura parece boa, os outros sumiram | o medidor, a conferência e o teste leem só a faixa do computador, nunca a mistura |
| Descobrir o silêncio no fim | horas mudas | ícone amarelo e alerta com 90 s de silêncio |
| Microfone sem permissão | o macOS não dá erro: entrega silêncio digital | microfone abaixo de -80 dB = mudo (voz fica perto de -32 dB, sala vazia perto de -60); alerta em 90 s |
| Mac dorme ou apaga a tela | gravação preta ou cortada | `caffeinate` amarrado ao gravador; Mac acordado com reunião chegando |
| Gravador morre (disco, energia) | arquivo para de crescer calado | o app vê o processo morto e avisa com o fim do log |
| Gravar em `.mp4` | corte abrupto corrompe | `.mkv`, legível mesmo cortado |
| Começar sem driver, sem dispositivo, sem disco, sem permissão | descobre-se no fim | pré-voo que RECUSA com o motivo em palavras |
| Reunião semanal na agenda | quem lê só o primeiro horário grava uma semana e perde as outras | lê a regra de repetição, as exceções, as remarcadas e as canceladas |

Tamanho: ~1,8 GB por hora (H.264 por hardware, 12 fps, 4 Mbps).

## Instalar

Precisa de macOS 13 ou mais novo, [Homebrew](https://brew.sh) e as Command
Line Tools (`xcode-select --install`). Na pasta do repositório:

    bash install.sh

Ele instala `ffmpeg`, `switchaudio-osx` e o driver `blackhole-2ch`, recarrega o
áudio, cria por código o dispositivo de saída **`Ipsio`** (toca no seu
alto-falante e manda o mesmo som ao BlackHole), cria um certificado local que
mantém as permissões entre atualizações e liga o app de barra de menus, que
volta sozinho a cada login. Pede a senha do Mac três vezes (driver, recarga do
áudio, certificado). Recusa rodar com gravação em andamento.

Depois, uma vez, a janela **Configurar o Ipsio** abre sozinha. Ela lista o que
o Ipsio precisa, uma linha por item, verde ou vermelha, e cada linha vermelha
tem o botão que resolve:

| Linha | O botão |
|---|---|
| ffmpeg, SwitchAudioSource, BlackHole | **Instalar**: abre o Terminal com o comando do Homebrew (o BlackHole pede a senha do Mac) |
| Saída de som `Ipsio` | **Criar**: um clique, sem senha |
| Permissão de Gravação de Tela | **Abrir Ajustes**: ligue "Ipsio"; o app fecha e reabre sozinho |
| Permissão de Microfone | **Permitir**. Vale até para aula: o BlackHole é uma entrada de áudio para o macOS |
| Microfone do modo reunião | **Abrir Som**, para escolher o microfone de verdade |
| Pasta das gravações, espaço em disco | **Escolher pasta** |
| Agenda (opcional) | **Conectar** |

A lista se confere de novo a cada poucos segundos: a linha fica verde assim que
o item fica pronto, onde quer que tenha sido resolvido. Com tudo verde, ela
oferece **Testar agora (20 s)**: grava, o Mac fala uma frase, mede, apaga e dá o
veredito (no modo reunião confere também o microfone).

Um passo só você faz: no Zoom, engrenagem, Áudio, Alto-falante = `Ipsio`; no
Teams, Configurações, Dispositivos; no Google Meet, já dentro da chamada,
Configurações, Áudio, Alto-falantes = `Ipsio`. O Meet NÃO segue a saída do
sistema: medido em uso real, ele escolhe a própria saída de som, e o Ipsio
trocar a saída do sistema ao gravar não basta.

A janela volta a abrir sozinha sempre que falta algo obrigatório, e a qualquer
hora pelo menu, **Conferir a instalação**. No Terminal: `ipsio doctor` (sai 0 só
com tudo completo). O `doctor` também AVISA, sem recusar e sem mudar o código de
saída, de duas coisas que custam gravação: o login automático do macOS
desligado (depois de um reinício por atualização ou queda de energia o Mac para
na tela de login, e nada grava até alguém entrar) e outro gravador vivo (um
ffmpeg capturando pelo avfoundation fora do Ipsio, ou um script antigo como o
`aula-grava.sh`): dois programas lendo o BlackHole ao mesmo tempo podem deixar
um deles mudo. Com a agenda conectada, a janela de instalação mostra o login
automático numa linha própria: vermelha quando desligado, sem travar o botão de
teste, porque com o FileVault ligado ele não tem como ser ligado. O Ipsio só
avisa; nunca muda a configuração de login.

## Usar

O círculo ao lado do relógio: branco parado, vermelho gravando, amarelo com
exclamação quando o som (ou o microfone) some por 90 s.

- **Gravar agora / Parar e salvar.** Ao parar, o veredito da gravação inteira
  sai na hora: `som OK (média -20 dB, silêncio em 3% do tempo)`,
  `GRAVAÇÃO SALVA, MAS MUDA` ou `GRAVAÇÃO SALVA, COM FALHAS DE SOM`. Gravação limpa vira notificação;
  problema vira popup.
- **Modo.** *Aula*: só o som do computador. *Reunião*: som do computador +
  o seu microfone (a entrada padrão do sistema, ou `MICROPHONE` na conf). O
  arquivo da reunião tem três faixas de áudio: **1** mistura, **2** só o
  computador (os outros), **3** só o microfone (você). As faixas separadas são
  para a transcrição saber quem falou.
- **Próximas gravações.** O que a agenda vai gravar. Clicar numa reunião pula
  (ou despula) só ela; pular a que está gravando para na hora. Parar à mão uma
  gravação da agenda também conta como pular.
- **Título, Pasta, Gravações recentes, Idioma (pt/en).** Arquivos em
  `~/Movies/Ipsio/AAAA-MM-DD_HH-MM Título.mkv`.

Pelo Terminal, a mesma receita (o app só chama este script):

    ipsio start | stop | level | check | status | test
    ipsio-calendar            # o que a agenda gravaria agora
    ipsio cut <arquivo> ['AAAA-MM-DD HH:MM HH:MM Nome' ...]
    ipsio open-link <link da reunião>   # com OPEN_LINK=1: abas de reunião antigas fechadas, o link numa janela nova

**Uma gravação, várias reuniões.** Uma gravação que atravessou reuniões
seguidas (começada à mão, ou deixada correr) fica um arquivo só. O `ipsio
cut` escreve um arquivo por reunião ao lado dela, `AAAA-MM-DD_HH-MM Nome.mkv`,
copiado com `ffmpeg -c copy` (sem recodificar, todas as faixas), cada um com
o seu `.sha256` e `.start`, só leitura. O original só é lido: mantém o nome, o
hash e a proteção contra escrita. As reuniões são linhas no formato do
`calendar.txt`, como argumentos; sem nenhuma, lê o `~/.ipsio/calendar.txt`, e
`-` lê da entrada padrão (linhas do `ipsio-calendar` também servem). O corte
sai do `.start` da gravação, no segundo (sem ele, do nome, no minuto):
reuniões coladas são cortadas no minuto em comum, uma sobreposta assume no fim
da primeira, um intervalo fica com a primeira reunião, e o primeiro e o último
pedaço guardam as margens. Uma cópia sem recodificar só começa num quadro-chave,
então um pedaço pode começar um ou dois segundos antes: nada se perde no
corte. Uma linha que ele não entende recusa o corte inteiro.

## Agenda: gravar sozinho

A cada 5 minutos o app lê as fontes configuradas. Cada reunião é gravada de
2 minutos antes do início a 5 minutos depois do fim, no modo reunião. Duas
reuniões seguidas viram dois arquivos: a primeira grava até o horário de
fim dela, e então a segunda assume. Um convite que se sobrepõe à reunião em
gravação nunca a corta; se terminar depois dela, assume nesse fim. Gravação começada à mão nunca é parada nem trocada pela agenda. Se a
leitura falhar (rede, por exemplo), vale a última lida, e o menu diz desde
quando. Depois de 2 horas sem uma leitura completa, a linha do menu vira aviso e
uma notificação diz o motivo: reunião marcada depois disso não entraria. Com
reunião nos próximos 15 minutos o Mac não entra em repouso por
ociosidade.

Reunião que atrasa não é cortada no fim do convite. Quando a gravação da
agenda chega ao fim mais o `CALENDAR_AFTER_MIN` e a faixa do computador (não a
do microfone) teve som nos últimos 2 minutos, ela continua em passos de 5
minutos, até `CALENDAR_EXTEND_MAX_MIN` (60). Para no primeiro passo que termina
com 2 minutos de silêncio, quando a próxima reunião começa ou quando alguém
para. O menu diz `estendida: a reunião ainda tem som`.

Quinze minutos antes de cada reunião da agenda (`CALENDAR_PREFLIGHT_MIN`), o
app roda as mesmas conferências do `ipsio doctor`, no modo em que a agenda
grava, mais as duas permissões dele, o disco livre para a reunião inteira
(cerca de 2 GB por hora além do `MIN_FREE_GB`) e a agenda desatualizada. O que
estiver vermelho vira notificação, o gancho `ON_ALARM` (`preflight`) e o ícone
amarelo até a reunião, enquanto ainda dá tempo de corrigir; tudo verde não diz
nada. Sem isso, a recusa só vinha no início, com a pessoa já na chamada. Não
roda durante uma gravação.

Opcional, desligado por padrão: com `OPEN_LINK='1'` na conf, um minuto antes
de cada reunião da agenda (`OPEN_LINK_BEFORE_MIN`) o app abre o link numa
janela limpa do navegador (`ipsio open-link <link>`). Um navegador que
restaura a sessão anterior entrava de novo em salas antigas, e a sala ouvia a
si mesma. Por isso ele antes fecha todas as outras abas de reunião (Meet,
Zoom, Teams, Webex) do `OPEN_BROWSER`, de trás para frente: o navegador
numera as abas pela posição, e fechar a aba 2 primeiro faria a aba 3 virar a
2 e a errada sair. Uma aba que já está na mesma reunião fica, e nenhuma
segunda abre (alguém pode ter entrado antes). Só link de reunião abre; cada
reunião abre uma vez, e nunca depois de passados outros tantos minutos do início. Na
primeira vez, o macOS pede para deixar o Ipsio controlar o navegador
(Automação). Um link que o navegador não abre dá alerta e o alarme
`open_failed` (abaixo).

Fontes (pode usar mais de uma; nenhuma credencial fica no código):

| Fonte | Como ligar | O que entra |
|---|---|---|
| **Calendário do Mac** (toda conta que já está no app Calendário) | menu, **Conectar agenda…**, **Calendário do Mac**, depois **Permitir** (ou `CALENDAR_MACOS=1` na conf) | os mesmos filtros do iCal; sem endereço para colar, nada sai do Mac |
| **iCal secreto** (Google, Outlook, iCloud) | menu, **Conectar agenda…**, cole o endereço (ou escreva em `~/.ipsio/calendar.url`, um por linha) | eventos com link de Meet, Zoom, Teams ou Webex; sem os de dia inteiro, cancelados e os que você recusou (com `CALENDAR_ME`) |
| **Lista** | `~/.ipsio/calendar.txt`, linhas `AAAA-MM-DD HH:MM HH:MM Nome` | tudo |
| **Comando** | `CALENDAR_COMMAND='...'` na conf; ele imprime linhas no formato da lista | tudo; é a porta para quem tem a agenda atrás de credencial própria (OAuth, API da empresa): a credencial fica no seu programa. Morto depois de 60 s |

No Google Agenda, o endereço iCal fica em Configurações, a sua agenda,
"Integrar agenda", **Endereço secreto no formato iCal**. Ele dá leitura da
agenda inteira a quem o tiver; por isso o **Conectar agenda…** recebe o endereço
num campo de senha, lê uma vez, só salva se ele respondeu um calendário (colar
errado nunca troca uma agenda que funciona) e grava `calendar.url` legível só
por você (`chmod 600`). O Ipsio nunca o imprime, nem em mensagem de erro. Para
conferir antes de confiar:

    ipsio-calendar

Limite conhecido: agenda do Outlook pode usar nome de fuso do Windows
(`E. South America Standard Time`). O Ipsio ainda não lê os blocos `VTIMEZONE`,
então esse evento cai no fuso do Mac, com aviso no menu. Fica certo enquanto o
Mac e a agenda estiverem no mesmo fuso.

## Configuração

`~/.ipsio/conf`, formato shell. O menu escreve; à mão também vale.

| Chave | Padrão | O que é |
|---|---|---|
| `MODE` | `class` | `class` (aula) ou `meeting` (reunião) |
| `MICROPHONE` | entrada padrão | nome exato do microfone no modo reunião |
| `TITLE` | vazio | entra no nome das gravações feitas à mão |
| `RECORDINGS_DIR` | `~/Movies/Ipsio` | onde ficam os `.mkv` |
| `OUTPUT_DEVICE` | `Ipsio` | o dispositivo de saída múltipla |
| `MIN_FREE_GB` | `20` | abaixo disso, recusa começar |
| `UI_LANGUAGE` | idioma do sistema | `pt` ou `en` |
| `CALENDAR_AUTO` | `1` | `0` desliga a gravação automática (a lista continua no menu) |
| `CALENDAR_BEFORE_MIN` / `CALENDAR_AFTER_MIN` | `2` / `5` | margens de cada reunião |
| `CALENDAR_PREFLIGHT_MIN` | `15` | minutos antes de cada reunião para a conferência; `0` desliga |
| `CALENDAR_EXTEND_MAX_MIN` | `60` | quanto a gravação da agenda pode passar da janela enquanto a faixa do computador ainda tem som; `0` desliga |
| `CALENDAR_MODE` | `meeting` | modo das gravações da agenda |
| `CALENDAR_ME` | vazio | seu e-mail na agenda, para pular o que você recusou |
| `CALENDAR_LINK_ONLY` | `1` | `0` grava também evento do iCal sem link |
| `CALENDAR_MACOS` | vazio | `1` lê o app Calendário do Mac (acima) |
| `CALENDAR_COMMAND` | vazio | fonte por comando (acima) |
| `OPEN_LINK` | `0` | `1` abre o link de cada reunião da agenda numa janela limpa do navegador antes do início (acima) |
| `OPEN_LINK_BEFORE_MIN` | `1` | quantos minutos antes do início o link abre |
| `OPEN_BROWSER` | `Google Chrome` | o navegador do `OPEN_LINK`, um Chromium (`Microsoft Edge`, `Brave Browser`) |
| `POST_RECORDING` | vazio | comando rodado depois de cada gravação salva, com o `.mkv` em `$1` (veja abaixo) |
| `TRANSCRIBE_COMMAND` | vazio | o motor do `transcribe.sh`: recebe uma faixa em `$1`, imprime o texto dela (veja abaixo) |
| `ON_ALARM` | vazio | comando rodado quando um alarme dispara, com o motivo em `$1` e a gravação em `$2` (veja abaixo) |
| `PROJETOS_SINAL_*` | vazio | reportar cada gravação a um painel de escritório (veja abaixo) |

### Depois de cada gravação

Toda gravação salva ganha, ao lado, um arquivo `.sha256` no formato que o
`shasum -a 256 -c` confere: prova de que o arquivo não foi alterado depois.
Em seguida, se houver `POST_RECORDING`, ele roda com o arquivo em `$1`; é por
aqui que entram a transcrição ou a cópia para outro disco. Os dois rodam em
segundo plano, com a saída em `~/.ipsio/post-recording.log` (com o código de
saída); um comando que falha nunca mexe no vídeo, e parar a gravação nunca
espera por eles. Cada gravação é entregue uma vez só (parar de novo não roda
outra vez), e o trecho de 10 s do **Testar agora** nunca é. O arquivo cortado,
cuja duração o ffprobe não lê (**ARQUIVO NÃO ABRE**), também ganha o `.sha256`
e vai para o `POST_RECORDING`: é o que mais precisa de prova.

    POST_RECORDING='~/bin/copiar-para-backup.sh'

### Transcrição (opcional)

O `transcribe.sh`, instalado ao lado do `ipsio.sh` no app, é um transcritor
para o gancho:

    POST_RECORDING='bash ~/Applications/Ipsio.app/Contents/Resources/transcribe.sh'
    TRANSCRIBE_COMMAND='~/bin/whisper-faixa.sh'

Ele transcreve cada lado na sua própria faixa, nunca a mistura (na mistura,
duas pessoas falando juntas viram uma frase só): numa reunião, a faixa 2 (o
computador: os outros) e a faixa 3 (o microfone: você); numa aula, a faixa 1.
Cada faixa sai com `ffmpeg -map 0:a:N -c copy` (sem recodificar) para uma
pasta de trabalho privada e vai para o `TRANSCRIBE_COMMAND` em `$1` (áudio
Matroska, `.mka`); o comando imprime o texto. O resultado fica ao lado do
vídeo, `<nome>.transcript.md`, uma seção por lado. Se um lado falha ou volta
vazio, nenhuma transcrição é escrita (um lado só pareceria que só os outros,
ou só você, falaram), o `post-recording.log` diz qual lado falta, e ele sai
com 1. O original só é lido. O motor é seu: o Ipsio não manda áudio para
lugar nenhum; um Whisper local, por exemplo:

    #!/bin/bash
    # ~/bin/whisper-faixa.sh: uma faixa entra, o texto dela sai (whisper.cpp)
    w="$1.wav"; trap 'rm -f "$w"' EXIT
    ffmpeg -nostdin -v error -i "$1" -ar 16000 -ac 1 "$w" &&
      whisper-cli -m ~/models/ggml-large-v3-turbo.bin -l pt -nt -np -f "$w"

Com um painel configurado (abaixo), uma transcrição completa vira
`reuniao_transcrita`.

### Quando um alarme dispara

O ícone amarelo e o alerta só servem a quem está olhando para o Mac. Se houver
`ON_ALARM`, ele roda a cada alarme, uma vez por episódio, com o motivo em `$1`
e a gravação em andamento em `$2`; é por aqui que entra um aviso no celular.

| Motivo (`$1`) | Quando |
|---|---|
| `silence` | 90 s seguidos sem som do computador |
| `microphone` | 90 s seguidos de microfone mudo, no modo reunião |
| `died` | o gravador parou sozinho (disco cheio, energia, erro) |
| `not_started` | uma reunião da agenda não começou a gravar (falta permissão, ou o início recusou); `$2` é o início da reunião, `2026-10-07_08-58` |
| `missed` | uma reunião da agenda passou com o app fora (Mac desligado, reiniciando ou sem ninguém logado); `$2` é o início da reunião |
| `preflight` | 15 minutos antes de uma reunião da agenda, algo que recusaria ou cortaria a gravação; `$2` é o início da reunião |
| `open_failed` | com `OPEN_LINK=1`, o navegador não abriu o link de uma reunião da agenda; `$2` é o início da reunião |

Roda em segundo plano, com a saída e o código de saída em
`~/.ipsio/alarm.log`; um comando que falha não muda nada na gravação. Sem
`ON_ALARM`, nada roda. Do Terminal: `ipsio alarm silence` dispara o comando à
mão, para testar.

    ON_ALARM='~/bin/avisar-celular.sh'

### Reportar cada gravação a um painel de escritório

Opcional, para um escritório que tem um painel com a rota `/projetos/sinal`.
Depois do `.sha256` e antes do `POST_RECORDING`, cada gravação salva vira duas
medidas (`tipo=operacao`): `reuniao_gravada` (1) e `minutos_gravados`. Uma
terceira, `reuniao_transcrita` (1), vem do `transcribe.sh` quando todos os
lados da gravação foram transcritos, com o mesmo `ref`: só o evento, nunca o
texto, que não tem campo no sinal.

| Chave (conf ou ambiente) | O que é |
|---|---|
| `PROJETOS_SINAL_URL` | o endereço base do painel; o sinal vai para `<base>/projetos/sinal` |
| `PROJETOS_SINAL_SECRET` | vai no cabeçalho `X-Projetos-Secret`, pela entrada do curl, nunca impresso |
| `PROJETOS_SINAL_DESLIGADO` | `1` = kill switch: nada entra na fila nem sai |
| `PROJETOS_SINAL_SAL` | sal opcional do `meta.caso_hash` (abaixo) |

O que nunca sai: o nome do arquivo, o título e a pasta (o nome de uma reunião
pode trazer o nome de uma pessoa). A referência (`ref`) é o SHA-256 da
gravação, o mesmo do `.sha256`, em grupos de 8 separados por `:`. O hex puro é
recusado pelo painel cerca de uma vez em 18, porque uma sequência de 11 ou 14
dígitos parece CPF/CNPJ lá. A `idempotencia` é `ipsio:<métrica>:<sha>`, então
um reenvio conta uma vez. Quando o nome da gravação tem um número CNJ de
processo e `PROJETOS_SINAL_SAL` está definido, `meta.caso_hash` é
`sha256(sal + os 20 dígitos)`, agrupado do mesmo jeito: o número nunca sai, e
o painel acha o caso fazendo o mesmo hash da lista dele com o mesmo sal. Sem
sal, não há `caso_hash`.

Todo sinal é gravado antes em `~/.ipsio/signals.jsonl` e depois enviado: 200
sai da fila, 400 (recusado) é descartado, o resto (sem rede, 403, 409, 5xx)
fica para a próxima gravação ou para `ipsio signals`, que drena a fila e diz o
que sobrou. Sem o endereço e o segredo, a fila só cresce. Cada envio, recusa e
descarte vai para `~/.ipsio/signals.log`. Um sinal que falha nunca toca no
vídeo nem impede o `POST_RECORDING`.

As chaves ficam em inglês nas duas línguas; o menu e as mensagens trocam.

## Permissões e assinatura

As permissões de Gravação de Tela e de Microfone são do **app**, não do
Terminal, e o macOS as amarra ao requisito designado da assinatura. Assinado
ad hoc, esse requisito muda a cada compilação e a permissão some calada (a
chave aparece ligada nos Ajustes e não vale). O `certificate.sh` cria uma vez
um certificado só deste Mac, e o requisito vira `identifier + certificate
leaf`, estável entre atualizações. Não precisa marcar o certificado como
confiável. Entrada fantasma de assinatura antiga: remova com "−" nos Ajustes
e ligue de novo.

## O que ele não resolve

- Só grava o que acontece **neste Mac**. Reunião aberta no celular sai como
  tela parada e som vazio.
- Mac desligado, dormindo com a tampa fechada ou com a sessão bloqueada não
  grava (tela bloqueada grava a tela de bloqueio).
- O volume das teclas pode não agir com a saída múltipla ativa; ajuste o
  volume dentro do app de reunião.
- A chave de assinatura que o `certificate.sh` cria fica no chaveiro do
  sistema, usável pelo `codesign` sem pergunta (é o que deixa a atualização
  reassinar sozinha). Um programa que já esteja rodando neste Mac poderia se
  assinar como Ipsio e herdar as permissões de Gravação de Tela e Microfone.
  Um certificado Developer ID, ou uma pergunta a cada assinatura, fecharia isso.

## Depois

A transcrição por faixa existe (`transcribe.sh`, acima). Separar os outros
entre várias pessoas, tirar o eco do alto-falante da sua faixa e a faxina de
disco (apagar o vídeo depois de N dias, guardando áudio e transcrição) estão
desenhadas em [`docs/DESIGN.md`](docs/DESIGN.md), ainda sem código.

## Desenvolver

    bash tests/test-ipsio.sh      # o script, com dublês: roda no Linux e no Mac
    bash tests/test-signals.sh    # o sinal ao painel de escritório, com um curl dublê (sem rede)
    bash tests/signal-mutants.sh  # planta defeitos no sinal e exige que a bancada reprove cada um
    swiftc -parse-as-library app/Schedule.swift tests/ScheduleTests.swift -o /tmp/t && /tmp/t
    bash tests/mutants.sh         # planta defeitos na agenda e exige que a bancada reprove cada um

O CI (GitHub Actions) roda `bash -n`, `shellcheck`, as duas bancadas, os
mutantes e a compilação do app num macOS de verdade.

Toda regra de gravação mora em `ipsio.sh`; o app decide ícone e alarme pela
linha de máquina `#state key=value` que fecha toda saída do script, nunca
pelo texto, que muda com o idioma.

## Licença

[GPL-3.0](LICENSE).
