# Prima

Atalhos de teclado no Mac. Aperte uma tecla e abra um aplicativo, um site ou uma pasta.

O Prima fica na barra de menus. Só as teclas que você configurou são interceptadas. O resto do teclado digita normal. Funciona no teclado do Mac e num teclado externo, como o AULA F75.

O botão de volume do AULA F75 continua só mudando o volume.

## Permissões

O macOS pede **Acessibilidade** para o Prima segurar a tecla configurada. Se também aparecer **Monitoramento de Entrada**, ative. Sem isso o atalho não dispara.

Se o F12 do teclado mexer no volume em vez de abrir o atalho, segure **Fn** ou ative em Ajustes do Sistema → Teclado a opção de usar F1, F2… como teclas de função.

## Compilar

Precisa do Xcode ou das Command Line Tools.

```sh
./build.sh
```

O script gera `Teclas.app`, assina e instala em `/Applications`. O nome que aparece no Dock é **Prima**. O identificador fica `com.oflaus.teclas` para o macOS não esquecer a permissão a cada atualização.

Os atalhos ficam em `~/Library/Application Support/Teclas/config.json`.

## Licença

[MIT](LICENSE)
