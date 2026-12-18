# Miaugic · primeira versão

Piloto do Miau SDK para Android e web. A base está fixada no commit testado do SDK. Não há conta, sincronização, anúncios ou coleta de uso nesta versão.

- **Mesão**: ajustes de vida, contadores por jogador e consulta de regras sem descartar a mesa. As alterações ficam no aparelho.
- **Regras**: consulta rápida com resumos em português, termos em português/inglês e busca por número. A tela de regras completas busca no TXT oficial em inglês, que o jogador baixa ou importa e pode consultar offline. No web, importe o TXT se o navegador bloquear o download direto do servidor da Wizards.
- **Atualizações no Android**: a compilação oficial consulta o manifesto do GitHub e oferece o APK novo. A instalação é confirmada no Android. Veja [release.md](docs/release.md) para habilitar publicação assinada.
- **Fora desta entrega**: decks, cotações da LigaMagic, ícone final, release assinada e publicação para terceiros.

Para rodar com Flutter 3.50.3:

```sh
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter run -d chrome
```

Projeto independente de fãs. Magic: The Gathering e suas regras pertencem à Wizards of the Coast. O texto de referência oficial é disponibilizado diretamente pela Wizards. Desenvolvido por: Clara Cavalcante.
