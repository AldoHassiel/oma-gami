# oma-gami

Un cajón cifrado escondido tras la esquina superior derecha de tu escritorio [Omarchy](https://omarchy.org). Doblas la esquina de la pantalla como una hoja de papel y debajo están tus archivos privados; la devuelves a su sitio y quedan bajo llave.

*[Read in English](README.md)*

![Se suelta un pasaporte escaneado en la esquina, se dobla la hoja, se desbloquea el cajón, se guarda en una carpeta y se cierra la hoja](preview.gif)

- **Meter archivos no pide contraseña.** Verlos, abrirlos y sacarlos, sí.
- **Cifrado de verdad**, con [age](https://age-encryption.org): contenido, nombres, fechas y carpetas. Se abre con una contraseña propia o con la de sudo, como prefieras.
- **Nada en tu carpeta personal**, así que no aparece en los gestores de archivos. Lo que abres se descifra solo en memoria.
- El reverso de la hoja es tu propia pantalla, con sus ventanas, reflejada y oscurecida como papel de verdad.
- Sigue tu tema. En español e inglés.

> **El cajón solo funciona con la barra abajo.** Con la barra arriba o a un lado, esa esquina es de la barra. La configuración te ofrece moverla; `omarchy bar position bottom` hace lo mismo.

## Instalación

```bash
omarchy plugin add https://github.com/AldoHassiel/oma-gami.git --enable
```

Eso es todo. La primera vez se abre sola una terminal que:

1. instala `age` si falta (pide sudo),
2. crea el almacén en `/var/lib/ogm` (pide sudo),
3. te pregunta qué contraseña abre el cajón: una propia (más seguro) o la misma de sudo,
4. deja el comando `oma-gami` en `~/.local/bin`,
5. te ofrece mover la barra abajo si está en otro lado,
6. te ofrece `SUPER + ALT + IMPR PANT` para capturar directamente al cajón, si esa tecla está libre.

Los dos últimos cambian tu configuración, así que solo ocurren si dices que sí. Si cerraste esa terminal, vuelve a abrirla con:

```bash
~/.config/omarchy/plugins/aldo.oma-gami/bin/oma-gami setup
```

**La contraseña no se puede recuperar.** Si la olvidas, se pierde lo que haya en el cajón. Si elegiste la de sudo, el cajón la conserva cuando cambies la de tu sesión; *Cambiar contraseña…* en el menú del cajón las vuelve a igualar.

Lo demás que usa (Python, `grim`, `slurp`, `wl-clipboard`) viene con Omarchy.

## Para qué sirve

- Escaneos de tu pasaporte, identificaciones y contratos.
- Códigos de recuperación y copias de tu base de contraseñas.
- Estados de cuenta y resultados médicos en un portátil que otros ven o usan.
- Un regalo que estás preparando, en una computadora compartida.

| | |
| --- | --- |
| ![La esquina se levanta para recibir un archivo](docs/drop.webp) | ![La hoja se detiene a la mitad y pide la contraseña](docs/password.webp) |
| Arrastra un archivo hasta la esquina y la hoja se levanta para recibirlo | Bloqueado, la hoja se detiene a la mitad y pregunta |
| ![Archivos y carpetas bajo el pliegue](docs/open.webp) | ![El menú del cajón](docs/menu.webp) |
| Archivos y carpetas en cuadrícula | Clic derecho para crear, pegar y ajustar |

## Uso

**Para abrirlo, pon el cursor justo en la esquina superior derecha, haz doble clic, mantén el segundo y arrastra hacia abajo.** En un touchpad, toca dos veces sin levantar el dedo en la segunda y deslízalo. Con un ratón también basta un solo clic mantenido.

| Haz esto | Y |
| --- | --- |
| Doble clic en la esquina, mantén y arrastra | La hoja se dobla siguiendo al cursor. Un poco para lo más reciente, hasta el fondo para verlo todo |
| Arrastra la hoja de vuelta a la esquina, o `Esc` | Cierra **y bloquea**, salvo que tengas un archivo abierto |
| Arrastra archivos o carpetas a la esquina | Se cifran y se borran los originales |
| Arrastra una imagen o un enlace desde el navegador | Se descarga directo al cajón |
| `Ctrl+V` con la hoja abierta | Guarda la imagen o el texto del portapapeles |
| Doble clic en un archivo | Lo abre en su aplicación. Lo que guardes vuelve al cajón |
| Doble clic en una carpeta, o en *Volver* | Entra, o sube un nivel |
| Arrastra un elemento | Lo coloca en la cuadrícula o lo mete en una carpeta. Fuera del pliegue, lo suelta en otras aplicaciones |
| Clic derecho en un archivo | Abrir, restaurar a donde estaba, eliminar |
| Clic derecho en la parte vacía | Nueva carpeta, documento o nota, pegar, cambiar la contraseña y elegir si el pliegue muestra tus ventanas o solo el fondo |

### Archivos que tienes abiertos

El cajón no se bloquea mientras vea que una aplicación tiene abierto uno de sus archivos. La hoja se pliega igual, y en la esquina queda un candado abierto con el nombre del archivo. Ciérralo y el cajón se bloquea solo en unos segundos. Hasta entonces **no está bloqueado**: cualquiera puede abrir la esquina sin contraseña.

Al pasar el cursor, el candado ofrece *Bloquear igualmente*, por si tienes prisa o da por abierto un archivo que no lo está: algunas aplicaciones, como LibreOffice, cuentan hasta que sales de ellas. Lo que no hubieras guardado en la aplicación se puede perder. Si después la aplicación no puede guardar, no la cierres: abre otra vez el archivo desde el cajón y copia tu texto.

Al bloquear la pantalla, también al suspender, pasa lo mismo: sin nada abierto, el cajón se bloquea; con archivos abiertos, se guarda lo que ya hayas guardado tú y todo se queda como estaba. Así que cierra tus archivos antes de irte.

No puede ver todas las aplicaciones: las que abren el archivo en una ventana que ya estaba en marcha, como algunos editores de código, y las de Flatpak pueden pasar desapercibidas. Entonces el cajón se bloquea con el archivo abierto. Lo que ya habías guardado está a salvo; si vuelves a guardar, la aplicación da un error, y no queda nada descifrado.

Los archivos nuevos que guardes junto a uno abierto entran en el cajón al bloquear, también los temporales que deje ahí una aplicación.

### Desde la terminal

```bash
oma-gami put archivo.pdf          # lo cifra y borra el original (--keep lo conserva)
echo hola | oma-gami put - --name nota.txt
oma-gami put-url https://…        # descarga directa al cajón
oma-gami paste                    # lo que haya en el portapapeles
oma-gami capture                  # una zona de la pantalla
oma-gami unlock                   # y después: list, open ID, restore ID, delete ID, mkdir NOMBRE, move ID… --to ID
oma-gami lock
oma-gami passwd                   # cambiar la contraseña
```

`oma-gami --help` muestra el resto.

## Qué protege y qué no

- Los archivos se cifran con una clave pública; la privada está cifrada con tu contraseña (scrypt). El almacén solo tiene nombres aleatorios y los tamaños van rellenados. Quien tenga acceso al disco sabrá que hay algo cifrado, no qué es.
- Con el cajón desbloqueado, la clave y los archivos que abres están en `$XDG_RUNTIME_DIR`, en memoria. Al bloquear se borran. Hasta entonces, los programas que corren con tu usuario pueden leerlos, y si falta memoria o el equipo hiberna, el sistema puede escribirlos en la swap; el cifrado de disco completo lo cubre.
- **Instantáneas.** Un archivo que ya estaba en tu disco puede seguir en instantáneas anteriores de btrfs después de meterlo en el cajón. Pegar, arrastrar desde el navegador y la captura directa no tocan el disco: úsalos para lo más delicado. Las instantáneas que incluyan `/var/lib` también pueden conservar la clave antigua cuando cambias la contraseña, y la contraseña vieja la sigue abriendo.
- Los SSD y btrfs no garantizan un borrado seguro, así que no se promete.
- Se quitan las miniaturas y las entradas de archivos recientes de lo que metes. Lo que cada aplicación guarde por su cuenta queda fuera de alcance. nvim, por ejemplo, tiene en disco un archivo de intercambio mientras editas, y el historial de deshacer hasta que se bloquea el cajón. Para evitar ambos con los archivos del cajón, añade esto a `~/.config/nvim/init.lua`:

  ```lua
  vim.cmd("autocmd BufReadPre,BufNewFile /run/user/*/.ogm/open/* setlocal noswapfile noundofile")
  ```
- Un archivo solo se borra cuando el sistema confirma que ninguna aplicación está escribiendo en él. Donde no puede saberlo, como en algunas carpetas de red o con archivos de otro usuario, el original se queda en su sitio y se te avisa, para que lo borres tú.
- El bloqueo termina entero o no cambia nada. Un archivo solo sale de la memoria cuando ya está a salvo en el cajón; si alguno no se puede guardar, por ejemplo porque el disco está lleno, el cajón sigue desbloqueado con todo en su sitio, te avisa y lo sigue intentando.
- Lo que guardas en un archivo abierto entra en el cajón en unos segundos. El texto que no has guardado solo está en la aplicación, y se pierde si cierras la sesión o se apaga el equipo.
- No ha pasado una auditoría independiente. Ten una copia de seguridad de lo que no puedas perder.

## Desinstalación

```bash
oma-gami uninstall
```

Quita el comando, el atajo de captura y su línea en `hyprland.lua` si los añadiste, sus ajustes y el plugin. Pregunta aparte antes de borrar lo que hay en el cajón, y lo conserva si no dices que sí; si quieres recuperar tus archivos, sácalos antes (clic derecho, *Restaurar*). `age` y la posición de tu barra se quedan como están.

## Archivos que toca

| Ruta | Cuándo |
| --- | --- |
| `/var/lib/ogm` | Al configurar. El almacén cifrado. `OMA_GAMI_STORE` lo pone en otro sitio |
| `~/.local/bin/oma-gami` | Al configurar. Un enlace al comando |
| `~/.local/state/oma-gami/settings.json` | Sus propios ajustes |
| `~/.config/omarchy/shell.json` | Solo si dejas que mueva la barra, con `omarchy bar position` |
| `~/.config/hypr/oma-gami.lua` y una línea `require` en `hyprland.lua` | Solo si aceptas el atajo de captura |
| `~/.cache/thumbnails`, `~/.local/share/recently-used.xbel`, `~/.local/state/nvim/{undo,backup}` | Quita los rastros de lo que entra en el cajón o se abre desde él |

## Desarrollo

```bash
python3 -m unittest discover -s tests                       # backend, con un sustituto de age
OMA_GAMI_REAL_AGE=1 python3 -m unittest discover -s tests   # con el de verdad
node tests/geometry.test.mjs && node tests/layout.test.mjs  # el pliegue y la cuadrícula
```

`Service.qml` tiene el estado y los gestos, `Corner.qml` las ventanas de cada pantalla, `StillOpen.qml` el candado, `Drawer.qml` el pliegue (dos semiplanos recortados y un reflejo, sin shaders) y `bin/oma-gami` el cifrado, en Python con la biblioteca estándar. Si enlazas una copia del repositorio en la carpeta de plugins, ejecuta `omarchy-restart-shell` después de cambiar el QML.

## Créditos

La idea de doblar el escritorio viene de **FoldStash**, una aplicación para Windows de la Microsoft Store, que vi en [esta publicación de @oBasim](https://x.com/oBasim/status/2133567296522293342). oma-gami está escrito desde cero para Omarchy, no usa su código ni sus gráficos y no tiene relación con ella.

El nombre es Omarchy + *origami*.

## Licencia

[MIT](LICENSE)
