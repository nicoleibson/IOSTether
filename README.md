# IOSTether

Proxy **SOCKS5** nativo para iPhone que convierte la conexión del teléfono en un
tethering simple para tu computadora. Incluye una app iOS con panel de estado,
comandos listos para copiar y código QR.

Pensada para compilarse desde Linux con [xtool](https://github.com/xtool-org/xtool)
y una cuenta Apple ID gratuita, y probada en un iPhone 7 con iOS 15.8.7.

## Qué hace

- Servidor **SOCKS5** (solo `CONNECT`, sin autenticación) escuchando en el iPhone
  en un puerto configurable (**1081** por defecto).
  - Resuelve DNS desde el iPhone y reenvía el tráfico TCP usando su conexión de red.
  - Estadísticas de conexiones activas, totales y tráfico subido/bajado.
  - Mensaje claro si el puerto está ocupado.
- **Panel** con estado del proxy, IP Wi‑Fi (`en0`), puerto y estadísticas.
- **Comandos para la PC** con botón de copiar:
  - `iproxy <puerto> <puerto>` (túnel USB).
  - `curl --socks5-hostname 127.0.0.1:<puerto> https://api.ipify.org` (prueba).
  - Configuración del proxy SOCKS5 del sistema en GNOME (`gsettings`).
- **QR** con las instrucciones para pasarlas a la PC.
- **Inicio automático** del proxy al abrir la app (activable).
- **Keep-alive en segundo plano** opcional: reproduce un bucle de audio
  silencioso (`UIBackgroundModes: audio`) para que iOS no suspenda el proxy al
  bloquear el teléfono o cambiar de app. Consume algo de batería.
- Dirección directa por Wi‑Fi (`<IP del iPhone>:<puerto>`) sin necesitar USB.

## Requisitos

- Linux con el entorno de xtool funcionando (ver la guía
  [xtool-linux-ios-guide](https://github.com/nicoleibson/xtool-linux-ios-guide)):
  Swift 6.4.4, xtool 1.25.0 y SDK de Darwin.
- iPhone con iOS 15 o superior.
- Cuenta Apple ID gratuita configurada en `xtool` (`xtool login`).
- En la PC: `libimobiledevice` (`iproxy`) y `curl`.

## Compilar e instalar

```bash
cd IOSTether

# Compilar y firmar/instalar en el iPhone conectado por USB
printf 'yes\n' | xtool dev
```

Notas:

- Con cuenta gratuita, xtool puede pedir revocar el certificado anterior si ya
  tenés otra app instalada: respondé `yes`.
- El perfil de desarrollo gratuito vence a los 7 días.
- La primera vez que se instala, confiá el perfil en el iPhone en
  **Ajustes → General → VPN y gestión de dispositivos**. Si no, `amfid` cierra
  la app al abrirla (`0xe8008025`).
- Cambiá `bundleID` en `xtool.yml` si lo necesitás.

### Por qué UIKit y no SwiftUI

Con el SDK 27 y el `ld64.lld` de Swift 6.4, SwiftUI enlaza `SwiftUICore.framework`,
que no existe en iOS 15, y la app crashea en `dyld`. Por eso la interfaz está
hecha en **UIKit** (enlaza solo UIKit, Foundation, CoreImage, AVFoundation y
Network) y funciona en iOS 15+.

## Uso

1. Abrí **IOSTether** en el iPhone. Con *Iniciar al abrir la app* activado, el
   proxy arranca solo (por defecto en el puerto **1081**).
2. Opcional: activá **Mantener activo en segundo plano** si vas a bloquear el
   iPhone o usar otra app.
3. En la PC, con el iPhone conectado por USB:

   ```bash
   iproxy 1081 1081
   ```

   Dejá ese comando corriendo en una terminal.

4. Probá el proxy desde otra terminal:

   ```bash
   curl --socks5-hostname 127.0.0.1:1081 https://api.ipify.org
   ```

   Debería responder la IP pública por la que sale el iPhone.

5. Para que las apps de tu escritorio usen el proxy, configurá un proxy SOCKS5
   en `127.0.0.1:1081` (en GNOME podés usar los comandos del bloque 3 de la app).

También podés usarlo sin USB desde la misma red Wi‑Fi, apuntando al
`<IP del iPhone>:1081` que muestra la app.

### Puerto ocupado

En algunos jailbreaks (por ejemplo Dopamine) el puerto `1080` ya está ocupado
por `launchd`/`PurpleRev` en `127.0.0.1`. Si al iniciar el proxy aparece
*“El puerto está ocupado”*, elegí otro puerto libre (por ejemplo `1081` o
`1088`) en la app y usá el mismo en `iproxy` y en la PC.

## Instalador autónomo para otra PC (`scripts/iostether`)

`scripts/iostether` es un **único archivo bash portable** que se copia a otra PC
Linux (Ubuntu/Debian, Fedora o Arch) y se encarga de instalar lo que falte y
levantar el tethering por USB.

Requisitos en el iPhone:

- Modo SOCKS5: app **IOSTether** abierta con el proxy iniciado.
- Modo transparente: jailbreak con OpenSSH accesible como `mobile` y Python en
  `/var/jb/usr/bin/python3` (jailbreak rootless, por ejemplo Dopamine).

Copiá el archivo a la PC (USB, `scp`, etc.), dale permiso de ejecución y usalo:

```bash
chmod +x iostether

# Modo transparente (equivale a ./iostether tether):
# instala dependencias, prepara la clave SSH y levanta sshuttle por USB.
./iostether

# Solo proxy SOCKS5 por USB (no necesita sudo):
./iostether socks
```

### Qué hace `./iostether` (modo transparente)

1. Detecta las dependencias faltantes y las instala con `apt`, `dnf` o `pacman`:
   `usbmuxd`, herramientas de `libimobiledevice`/`libusbmuxd` (`iproxy`),
   `openssh-client`, `sshuttle`, `iproute2` y `curl`. En Ubuntu/Debian instala
   `libusbmuxd-tools` y `libimobiledevice-utils` si están disponibles.
2. Inicia `usbmuxd` si no está corriendo y comprueba que el iPhone esté
   conectado por USB (`idevice_id`).
3. Levanta `iproxy 2222 22` si el puerto no está siendo reenviado ya.
4. Genera `~/.ssh/id_ed25519` si no existe y, si la clave todavía no está
   autorizada en el iPhone, ejecuta `ssh-copy-id` (pide la contraseña del
   usuario `mobile` del iPhone; no la guarda).
5. Crea la interfaz dummy `iostether0` (`10.255.255.1/32`) con la ruta por
   defecto de métrica `10000` y ejecuta `sshuttle` contra el iPhone por USB con
   `--dns --to-ns 1.1.1.1 --disable-ipv6`.
6. Pide `sudo` automáticamente solo cuando hace falta. Si ya hay otro `sshuttle`
   en ejecución, se niega a iniciar un segundo túnel y no toca nada.
7. Con `Ctrl+C` detiene `sshuttle` y elimina únicamente la interfaz, ruta e
   `iproxy` que haya creado él mismo.

### Otros comandos

```bash
./iostether tether            # igual que ./iostether
./iostether socks [local [iphone]]  # SOCKS5 por USB (por defecto 1081 1081)
./iostether install           # solo dependencias + clave SSH
./iostether install --dry-run # muestra qué paquetes instalaría, sin instalar
./iostether install-key       # autoriza la clave SSH en el iPhone
./iostether status            # diagnóstico de dependencias, iPhone y túneles
./iostether test tether       # prueba https://api.ipify.org por el túnel
./iostether test socks        # prueba https://api.ipify.org por SOCKS5
./iostether --help            # ayuda y variables configurables
```

Opciones útiles:

- `--no-install`: falla con un mensaje claro si falta alguna dependencia en
  lugar de instalarla.
- `--dry-run`: solo con `install`; muestra el gestor detectado y los paquetes.
- `socks` no usa `sudo`; si el puerto local ya está escuchando, no lanza otro
  `iproxy` ni lo detiene al salir.

Variables de entorno principales (todas documentadas en `--help`):

| Variable | Valor por defecto | Uso |
| --- | --- | --- |
| `IOSTETHER_SSH_USER` | `mobile` | Usuario SSH del iPhone |
| `IOSTETHER_SSH_KEY` | `~/.ssh/id_ed25519` | Clave privada SSH |
| `IOSTETHER_TUNNEL_PORT` | `2222` | Puerto local de `iproxy` para SSH |
| `IOSTETHER_IPHONE_PYTHON` | `/var/jb/usr/bin/python3` | Python remoto para `sshuttle` |
| `IOSTETHER_DNS` | `1.1.1.1` | DNS usado por `sshuttle` |
| `IOSTETHER_SOCKS_PORT` | `1081` | Puerto SOCKS por defecto |
| `IOSTETHER_DUMMY_IF` / `IOSTETHER_DUMMY_IP` | `iostether0` / `10.255.255.1` | Interfaz dummy |
| `IOSTETHER_ROUTE_METRIC` | `10000` | Métrica de la ruta dummy |

Para tenerlo siempre a mano en `/usr/local/bin`:

```bash
sudo install -m 755 scripts/iostether /usr/local/bin/iostether
iostether status
```

## Tethering transparente para toda la PC (sshuttle por USB)

Si querés que **todas** las apps de la PC salgan por el iPhone (TCP + DNS) sin
configurar proxies por aplicación, y que siga funcionando con la Wi‑Fi de la PC
apagada, usá el modo transparente de `scripts/iostether` (o el alias
`scripts/tether-usb.sh`, que delega en `./scripts/iostether tether`):

```bash
./scripts/iostether tether
# o bien: sudo ./scripts/tether-usb.sh
```

El método que usa es el mismo que se describe a continuación:

- Crea una interfaz dummy `iostether0` con IP `10.255.255.1/32` y agrega una
  ruta por defecto de baja prioridad (`metric 10000`). Es necesaria porque
  `sshuttle` redirige en la cadena `OUTPUT` de iptables y, sin ninguna ruta por
  defecto (Wi‑Fi apagada), el kernel descarta los paquetes antes de llegar ahí.
  Además evita usar `127.0.0.1` como origen, que haría que el kernel descarte
  las respuestas del `REDIRECT`.
- Lanza `sshuttle` contra el iPhone por `localhost:2222` (USB), con
  `--dns --to-ns 1.1.1.1 --disable-ipv6` y Python en
  `/var/jb/usr/bin/python3` (en jailbreak rootless no existe `/bin/sh`).
- Al salir con `Ctrl+C` elimina la interfaz y la ruta dummy.

Mientras corre, podés apagar la Wi‑Fi de la PC y navegar normalmente:

```bash
curl https://api.ipify.org
```

## Seguridad

El proxy SOCKS5 **no requiere autenticación** y escucha en todas las interfaces
del iPhone, incluyendo la red Wi‑Fi local. Cualquiera en tu red local podría
usarlo mientras está activo. Usalo solo en redes de confianza y desactivalo
cuando no lo necesites.

## Estructura

```
Sources/IOSTether/
  AppDelegate.swift          Arranque y valores por defecto
  TetherViewController.swift UI en UIKit
  ProxyServer.swift          Servidor SOCKS5 (Network.framework)
  NetworkInfo.swift          IP Wi‑Fi (en0)
  BackgroundKeepAlive.swift  Audio silencioso en segundo plano
  QRCode.swift               Generación de QR con CoreImage
  Info.plist                 UIBackgroundModes=audio, permiso de red local
Package.swift                iOS 15+, Swift 5 language mode
xtool.yml                    Bundle ID y ruta del Info.plist
scripts/iostether           Cliente autónomo portable (instala deps + túnel)
scripts/tether-usb.sh       Alias de compatibilidad → iostether tether
```

## Licencia

MIT — ver [LICENSE](LICENSE).
