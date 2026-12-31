# AmdRollback

Programa simples para Windows que volta o driver AMD Adrenalin para uma versão anterior. Escolhes a versão numa lista e ele trata do resto.

O instalador da AMD apaga o driver antigo, por isso o "Reverter controlador" do Windows muitas vezes não funciona.

> **Estado:** a deteção, a lista, o download e a verificação foram testados numa RX 7600 com Windows 11. A instalação em si ainda não foi testada.

## Usar

1. Carrega em **Code → Download ZIP** e extrai a pasta toda.
2. Abre `AmdRollback.bat`. Se o Windows avisar que o ficheiro veio da Internet, carrega em **Mais informações → Executar mesmo assim**.
3. A versão anterior já vem escolhida; muda se quiseres outra. Fecha jogos e vídeos e carrega em **Instalar**.
4. Reinicia no fim e desliga as atualizações automáticas no AMD Software, para ele não voltar a instalar a versão nova.

A placa é reconhecida automaticamente. Se não for, escolhe-a na lista que aparece.

## O que faz

1. Lê o modelo da placa e a versão instalada.
2. Procura no site da AMD as versões publicadas para essa placa. Não há versões nem links fixos no código.
3. Descarrega o instalador oficial (600 MB a 1,7 GB) para a pasta `instaladores`.
4. Verifica a assinatura digital da AMD e procura o ID da tua placa dentro do instalador. Se não a suportar, não instala.
5. Tenta criar um ponto de restauro, instala e confirma que a versão ficou ativa.

## Sem janela

`Voltar driver AMD.bat` volta diretamente à versão anterior. Também aceita opções:

| Opção | Efeito |
| --- | --- |
| `-Listar` | mostra as versões disponíveis |
| `-Versao X.Y.Z` | instala essa versão |
| `-Simular` | mostra o que faria, sem alterar nada |
| `-SoDescarregar` | só descarrega e verifica o instalador |
| `-Placa "RX 7600"` | indica o modelo, se a deteção falhar |
| `-Sim` | não pede confirmação |
| `-Reiniciar` | reinicia o PC no fim |
| `-SemPontoRestauro` | não cria ponto de restauro |

## Requisitos

- Windows 10 ou 11 de 64 bits
- Placa ou gráficos integrados AMD com drivers Adrenalin no site da AMD

Em portáteis, o fabricante pode usar um driver próprio; nesse caso, prefere o dele.

Projeto não oficial, sem ligação à AMD. O instalador da AMD não está incluído.
