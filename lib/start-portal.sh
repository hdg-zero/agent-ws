# Démarrage automatique du portail GTK pour les applications Wayland (sélecteurs de fichiers)
if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -x /usr/lib/xdg-desktop-portal-gtk ]; then
  if ! dbus-send --session --dest=org.freedesktop.DBus --type=method_call --print-reply /org/freedesktop/DBus org.freedesktop.DBus.GetNameOwner string:"org.freedesktop.impl.portal.desktop.gtk" >/dev/null 2>&1; then
    /usr/lib/xdg-desktop-portal-gtk -r >/dev/null 2>&1 &
  fi
fi
