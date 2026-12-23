# Pixel 9 + Android 17 Canary: root, скрытие, Strong Integrity, Vector

Мои заметки по настройке Pixel 9 (tokay) на Android 17 Canary. Итог: Google Play
отдаёт STRONG, Mir Pay и банки открываются без ругани на root, Vector работает
без циклов падения `system_server`.

## Что где лежит

- `scripts/patch_vector_a17.py` — патчер Vector для Android 17
- `scripts/patch_trickystore_a17.py` — патчер Tricky Store OSS
- `templates/` — примеры конфигов (`security_patch.txt`, `target.txt`,
  `custom.pif.prop`, `hma-config.example.json`, `zn_storage_fix.sh`)

ZIP-модули в репо не лежат — качайте из релизов авторов. Свой `keybox.xml`
никуда не выкладывайте.

## Стек, на котором работало

| | |
|---|---|
| Устройство | Pixel 9 (`tokay`) |
| Прошивка | Android 17 Canary, `ZP11.261016.008`, SDK 37, патч `2026-11-05` |
| Root | ReSukiSU `v4.2.0-rc3` (`ksud 35171`) |
| Zygisk | Zygisk Next `1.5.3` (`linker: builtin`, DenyList off) |
| Скрытие | Nohello `v0.0.7`, HMA-OSS Zygisk `oss-177` |
| Аттестация | Tricky Store OSS `v3.1.0` (patched), Play Integrity Fork `v19` |
| Xposed | Vector `canary-3119` (patched) — по желанию |

## Что отвалилось на SDK 37

- **NeoZygisk 2.4** — ошибки `solist`, `system_server` нестабилен. Ушёл на Zygisk Next 1.5.3+.
- **Tricky Store 1.4.1 (закрытый)** — EC-аттестация на SDK 37 не проходит. Нужен Tricky Store OSS 3.1.0+ с патчем.
- **Integrity Box** — тащит лишние скрипты в `service.d` и `Box-Brain`. Заменил на Play Integrity Fork 19+.
- **Pay Security Bypass 1.0.4** — крашит Mir Pay с `AssertionError` (`AndroidVMTools` умеет максимум до SDK 36). Убрал, Mir Pay без него работает.
- **Vector 3080** — загоняет `system_server` в цикл падений. Нужен `canary-3119+` с патчем.

## Симлинк `libbinder.so` — корень зла

Проверяем:

```sh
adb shell "readlink -f /system/lib64/libbinder.so"
```

- Вывод `/system/lib64/libbinder.so` → сток ставится как есть
- Вывод `/system/lib64/libcore_bundle.so` → это Android 17 Canary, нужен патч

Что происходит: `dl_iterate_phdr` отдаёт реальный путь к бандлу, а два модуля
ищут именно `libbinder.so`. Спотыкаются:

**Tricky Store OSS 3.1.0.** Грузит `libTrickyStoreOSS.so` в `keystore2`, PLTI
лоадер валится с `Failed to find libbinder.so via dl_iterate_phdr` и `Binder
interception initialization failed`. Демон выходит с кодом 1 при старте.
Подвох: `tee_status` при этом всё равно показывает `teeBroken=false`, а
`libTrickyStoreOSS.so` остаётся в `/proc/$(pidof keystore2)/maps`. Поверхностная
проверка выглядит зелёной, хотя перехват аттестации мёртв.

**Vector canary-3119.** В `libzygisk.so` ловит ту же ошибку (`Could not find any
mappings for libbinder.so`), caller ID остаётся 0, IPC сбрасываются (`Vector
reached system_server but its bridge never answered`).

Что делают оба скрипта: в `.rodata` меняют единственную 12-байтовую строку
`"libbinder.so"` на `"re_bundle.so"` (тоже 12 байт, из бандлов Android 17
совпадает только с `libcore_bundle.so`). `.dynstr` (`DT_NEEDED`) не трогают и
проверяют, что не изменилась.

В `main` у `beakthoven/TrickyStoreOSS` поддержку `libcore_bundle.so` уже
добавили (после тега `v3.1.0`, релиза ещё нет). На свежих сборках сначала
`--dry-run`.

## Про 3120

Патчится тем же скриптом, что 3119. У меня сработало: замена в `.rodata` по
смещению `0x52e0d`, `sha256` пересчитался, установщик хэш принял.

Но: в issues у Vector есть жалобы на 3120 — краши `system_server` (issue #1145)
и зависания загрузки на некоторых устройствах (issue #1127). В README указана
3119 как проверенная, на ней и стоит сидеть, если не хочется ловить сюрпризы.
Если всё же ставите 3120 — держите под рукой 3119 на откат.

## Бэкап и бутлуп

Перед заменой модулей:

```sh
adb shell "su -c 'mkdir -p /data/adb/backup && cp -a /data/adb/modules /data/adb/tricky_store /data/adb/lspd /data/adb/backup/'"
```

Если после установки телефон ушёл в бутлуп — зажмите громкость вниз на старте.
KernelSU / ReSukiSU загрузится в safe mode без модулей. С поднявшимся ADB можно
выключить проблемный модуль точечно:

```sh
/data/adb/ksud module disable <id>
```

## ReSukiSU: что включить, что выключить

Nohello прячет маунты в Zygisk и конфликтует с ядерным `kernel_umount`.
Выключаем `kernel_umount`, оставляем `selinux_hide`:

```sh
adb shell "su -c '/data/adb/ksud feature set kernel_umount 0 && /data/adb/ksud feature set selinux_hide 1 && /data/adb/ksud feature save'"
```

`/data/adb/ksud feature list` должен показать включёнными `su_compat`,
`selinux_hide`, `sulog`, `adb_root`, а `kernel_umount` — `[DISABLED]`.

Отдельная ловушка — App Profiles. Не давайте банкам/платёжкам/мессенджерам
кастомный профиль без root с выключенным `umount`. Это пишет `umount_modules=0`
в `/data/adb/ksu/.allowlist` и ломает размонтирование для этого пакета.
Оставляйте их на дефолтном unrooted профиле.

## Ставим модули

Если `readlink -f /system/lib64/libbinder.so` показал `libcore_bundle.so` —
сначала патчим Tricky Store:

```sh
python scripts/patch_trickystore_a17.py Tricky-Store-OSS-v3.1.0-172-41383f5-Release.zip -o Tricky-Store-OSS-v3.1.0-a17-patched.zip
```

Если `v3.1.0` уже стоит — скрипт умеет патчить и отдельный
`libTrickyStoreOSS.so` из `/data/adb/modules/tricky_store/` (сначала бэкап).

Ставим пять модулей подряд, один ребут:

1. **Zygisk Next** `1.5.3+` — `Enforce DenyList` в WebUI выключен, иначе Nohello, HMA-OSS и Vector отвалятся
2. **Nohello** `v0.0.7+` — с Zygisk Next `>= 521` сам создаёт `/data/adb/nohello/no_clr_ptracemsg` и `no_dirtyro_ar`
3. **HMA-OSS** `oss-177+` — `HMA-OSS-ZYGISK-*.zip` + APK менеджера
4. **Tricky Store OSS** — пропатченный `v3.1.0` или новый с `libcore_bundle.so`
5. **Play Integrity Fork** `v19+`

## Конфиги Tricky Store OSS + PIF

Свой валидный неотозванный keybox — в `/data/adb/tricky_store/keybox.xml`.
Срок действия сертификатов проверьте через `openssl`, иначе будете искать
поломку в модулях, а дело в мёртвом ключе.

Из `templates/`:

- `security_patch.txt` → `/data/adb/tricky_store/security_patch.txt`. Дата = `getprop ro.build.version.security_patch`
- `target.txt` → `/data/adb/tricky_store/target.txt`. Банки/платёжки/мессенджеры с `!` на конце (`ru.nspk.mirpay!`, `com.whatsapp!`). Не пихайте туда всё подряд
- `custom.pif.prop` → `/data/adb/modules/playintegrityfix/custom.pif.prop`. При рабочем keybox — `spoofProvider=0`, иначе PIF перебьёт аппаратную аттестацию

Дальше Action у Play Integrity Fork или ребут.

## «Insufficient storage» в Play Store

На SDK 37 Zygote монтирует хранилище раньше, чем Zygisk Next 1.5.3 переключает
`FORCE_DENYLIST_UNMOUNT`-таргеты (`com.android.vending`,
`com.google.android.gms` от PIF) в namespace `zn-nsdaemon-zygote`. Внутри этого
namespace `/storage` пустой, Play не видит `/storage/emulated/0`, и любая
установка падает с «Insufficient storage» (`mFinalStatus=-115`), даже когда
места полно.

Лечится: `templates/zn_storage_fix.sh` в `/data/adb/boot-completed.d/`. После
подъёма FUSE скрипт биндит `/mnt/user/0` на `/storage`:

```sh
adb push templates/zn_storage_fix.sh /data/local/tmp/zn_storage_fix.sh
adb shell "su -c 'mv /data/local/tmp/zn_storage_fix.sh /data/adb/boot-completed.d/zn_storage_fix.sh && chown root:root /data/adb/boot-completed.d/zn_storage_fix.sh && chmod 0755 /data/adb/boot-completed.d/zn_storage_fix.sh && sh /data/adb/boot-completed.d/zn_storage_fix.sh'"
```

## HMA-OSS

Проще в приложении, чем в JSON руками:

1. HMA-OSS → системный сервис должен быть loaded, Mode 1
2. Template Manage → создать blacklist-шаблон `root_hide`
3. В `root_hide`: root-менеджеры (`com.resukisu.resukisu`, `com.topjohnwu.magisk` если остался), сам `org.frknkrc44.hma_oss`, терминал, блокировщики хостов, APK всех Xposed-модулей
4. App Manage → `ru.nspk.mirpay`, `com.android.vending`, `com.google.android.gms`, `com.google.android.apps.walletnfcrel`, банки/мессенджеры. Hiding on, Blacklist, Exclude System Apps on, шаблон `root_hide`

Если всё же правите `templates/hma-config.example.json` и пушите в
`/data/misc/hide_my_applist_bwpjugplvntusdea/config.json` — поправьте владельца,
иначе `system_server` проигнорирует:

```sh
adb shell "su -c 'chown system:system /data/misc/hide_my_applist_bwpjugplvntusdea/config.json && chmod 0600 /data/misc/hide_my_applist_bwpjugplvntusdea/config.json'"
```

## Mir Pay, банки, WhatsApp

Если Mir Pay уже открывался до настройки скрытия — он запоминает ошибку
`0111000003` и таскает её даже после починки. Сброс:

```sh
adb shell "su -c 'pm clear ru.nspk.mirpay'"
```

Открываем, даём геолокацию, доходим до экрана добавления карты. Pay Security
Bypass 1.0.4 на Android 17 не ставьте. И помните: антифрод банки меняют когда
хотят, а запуск приложения ≠ токенизация карты и оплата по NFC. Тестируйте
оплату сами.

WhatsApp и похожие (Play Integrity + серверные проверки): сначала STRONG, потом
`com.whatsapp!` в `target.txt`, потом скрытие root-пакетов в HMA-OSS. Если до
этого было много неудачных попыток входа со сломанной аттестацией или через
публичные прокси — серверы WhatsApp могут временно держать блокировку на своей
стороне даже при зелёном Play Integrity.

## Vector (Xposed)

Качаем `Vector-v2.2-3119-Release.zip` из релизов JingMatrix/Vector. Если
readlink показал `libcore_bundle.so` — патчим до установки:

```sh
python scripts/patch_vector_a17.py Vector-v2.2-3119-Release.zip -o Vector-v2.2-3119-a17-patched.zip
```

Скрипт меняет строку в `.rodata` внутри `lib/arm64-v8a/libzygisk.so` и
пересчитывает `lib/arm64-v8a/libzygisk.so.sha256` в архиве — чтобы `customize.sh`
принял хэш. Полученный ZIP в ReSukiSU, ребут.

Менеджер Vector: из уведомления, через Action в ReSukiSU, или кодом
`*#*#832867#*#*`. В Scope каждого Xposed-модуля — только нужные приложения, APK
самих модулей — в `root_hide` в HMA-OSS. Перед обновлением Vector прогоняйте
новый ZIP через `--dry-run`.

Про 3120 — см. раздел выше.

## Проверка

После ребута по ADB:

```sh
adb shell "su -c 'ps -A | grep -i tricky'"
adb shell "su -c 'logcat -d TrickyStoreOSS:W *:S'"
adb shell "su -c 'cat /data/adb/tricky_store/tee_status'"
adb shell "su -c '/data/adb/modules/zygisksu/bin/zygiskd status'"
adb shell "su -c '/data/adb/ksud module list'"
adb shell "su -c '/data/adb/modules/zygisk_vector/cli status'"
```

Что должно быть:

- `ps -A | grep -i tricky` — живой `TrickyStoreOSS`. Пусто = демон упал при старте
- `logcat -d TrickyStoreOSS:W *:S` — пусто (нет `Failed to find libbinder.so`, нет `CannotAttestIds`)
- `tee_status` — `teeBroken=false`
- `zygiskd status` — `inject_state:1`, `modules_with_issue:0`, `enforce_denylist:0`
- `ksud module list` — у Nohello положительные unmount-счётчики, у HMA-OSS Zygisk `[System service loaded]`
- `vector/cli status` — `Framework Version: 2.2` (`3119`), в `/data/adb/lspd/log/verbose_*.log` — `Successfully injected Vector IPC binder for applications.`, `system_server` не перезапускается

В конце — встроенная проверка Play Integrity: Google Play → Настройки → О
приложении → 7 раз по версии Play Store → Общие → Для разработчиков → Проверка
целостности. С рабочим keybox и пропатченным Tricky Store OSS должно прийти:

```
Labels: [MEETS_BASIC_INTEGRITY, MEETS_DEVICE_INTEGRITY, MEETS_STRONG_INTEGRITY]
```