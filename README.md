# Jphinance

Aplicativo pessoal de finanças em SwiftUI para macOS 13 ou superior. Inclui orçamento, agenda, gastos mensais, metas e caixinhas.

## Estrutura

- `Sources/`: código SwiftUI do aplicativo.
- `dist/Jphinance-Mac-1.1.2.zip`: pacote distribuído do app macOS, com ícone, iniciador e uma cópia das fontes usadas pelo iniciador.
- `docs/estrutura.md`: responsabilidades dos arquivos e cuidados para atualizar o pacote.

## Executar

Baixe e descompacte `dist/Jphinance-Mac-1.1.2.zip`. Abra `Jphinance.app` em um Mac com compilador Swift e SDK do macOS instalados. Na primeira execução, o iniciador compila as fontes incluídas em `Jphinance.app/Contents/Resources/Sources`.

## Backup dos dados

Em **Ajustes → Backup dos dados**, exporte um arquivo JSON protegido por senha. Para restaurar, escolha o arquivo, digite a senha e confira a prévia. O mesmo arquivo pode ser usado na versão Mac e no PWA.

A importação preserva os registros atuais em caso de conflito por padrão. É possível escolher a versão do arquivo na prévia. Guarde a senha com segurança para poder abrir o backup.

## Sincronização

O app funciona localmente. Para habilitar a sincronização, configure `JphinanceSyncHost` em `Contents/Resources/NativeInfo.plist` com o domínio do serviço. Não coloque links privados, chaves ou dados financeiros no repositório.

O aplicativo para iPhone é mantido em [Jphinance-PWA](https://github.com/JotaDiasss/Jphinance-PWA).

## Conta e sincronização

O Mac usa o mesmo Supabase do PWA. O código lê `JphinanceSupabaseURL` e `JphinanceSupabasePublishableKey` dos metadados do app. Para empacotar a versão configurada, execute `bash scripts/package-mac.sh <versão> <build> <arquivo.zip>` com `JPHINANCE_SUPABASE_URL` e `JPHINANCE_SUPABASE_PUBLISHABLE_KEY` no ambiente.

Nos Ajustes, a conta guarda a sessão e a chave no Acesso às Chaves. A fila e o livro da conta ficam no SQLite local. Use **Copiar dados locais** para levar à conta os registros do modo local que ainda faltarem. Guarde o código de recuperação para desbloquear o cofre em outro aparelho.
