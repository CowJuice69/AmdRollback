# AmdRollback

Script para Windows que volta o driver AMD Adrenalin para a versão que tinhas antes da atual.

O instalador da AMD apaga o driver antigo, por isso o "Reverter controlador" do Windows muitas vezes não funciona. O AmdRollback descobre a versão anterior, descarrega-a do site da AMD, verifica-a e instala-a.

> **Estado:** a deteção, o download e a verificação foram testados numa RX 7600 com Windows 11. A instalação em si ainda não foi testada.

## Usar

1. Guarda o trabalho e fecha jogos e vídeos. O ecrã pisca durante a instalação.
2. Faz duplo clique em `Voltar driver AMD.bat` e aceita o pedido de administrador.
3. Confirma com `s` e reinicia no fim.
4. Desliga as atualizações automáticas no AMD Software, para ele não voltar a instalar a versão nova.

## Opções

```powershell
& ".\Voltar driver AMD.bat" -Simular          # mostra o que faria, sem alterar nada
& ".\Voltar driver AMD.bat" -SoDescarregar    # só descarrega e verifica o instalador
& ".\Voltar driver AMD.bat" -Versao 26.11.2   # instala uma versão concreta
```

| Opção | Efeito |
| --- | --- |
| `-Sim` | não pede confirmação |
| `-Reiniciar` | reinicia o PC no fim |
| `-SemPontoRestauro` | não cria ponto de restauro |

## Como funciona

1. Lê a versão ativa no registo do Windows e o histórico em `setupapi.dev.log`. Sem histórico, procura a versão anterior no site da AMD.
2. Descarrega o instalador de `drivers.amd.com` (cerca de 1,7 GB) para a pasta `instaladores`.
3. Verifica a assinatura digital da AMD e, nas versões conhecidas, o SHA-256.
4. Tenta criar um ponto de restauro.
5. Instala e confirma que a versão pretendida ficou ativa.

## Requisitos

- Windows 10 ou 11 de 64 bits
- Placa Radeon RX 5000 ou mais recente (as mais antigas usam outro pacote)
- Cerca de 1,7 GB para o download, mais espaço para a instalação

Projeto não oficial, sem ligação à AMD. O instalador da AMD não está incluído no repositório.
