import '../l10n/l10n.dart';

/// What the app says about encrypted conversations, word for word as the desktop says it (PLAN-E2E-CLIENTES.md, its
/// notices): test/e2e/notices_test.dart holds both to the table in test/e2e/e2e-conventions.json, which the desktop's
/// test reads too. Each has its Spanish beside it, as the desktop's es.json says it; the app shows the one of its
/// language ([said]).
enum Notice {
  recoveryTitle('Save your recovery key', 'Guarda tu clave de recuperación'),
  recoverySaved('I saved it', 'Ya la guardé'),
  waiting('Waiting for this message', 'Esperando este mensaje'),
  waitingDetail(
    "It will show up when the sender's device delivers it.",
    'Aparecerá cuando el dispositivo del remitente lo entregue.',
  ),
  // A message from before this device joined the conversation's group, which nothing will deliver (mobile#409).
  beforeDevice('Not on this device', 'No está en este dispositivo'),
  beforeDeviceDetail(
    'It was sent before this device joined. Anyone who has it can share it with you.',
    'Se envió antes de que este dispositivo entrara. Cualquiera que lo tenga puede compartírtelo.',
  ),
  noDevice(
    "{name} can't receive encrypted messages yet. Your device will pass them on when they can.",
    'Todavía no se pueden enviar mensajes cifrados a {name}. Tu dispositivo se los pasará cuando sea posible.',
  ),
  keyChanged("{name}'s security key changed.", 'La clave de seguridad de {name} cambió.'),
  keyChangedVerified(
    'You had verified {name}. Check their security number before you send.',
    'Habías verificado a {name}. Revisa su número de seguridad antes de enviar.',
  ),
  // A contact's security number, the mark of one the person verified, and the yes a verified one's changed key asks
  // for before anything more goes to them (Tasks 28 and 29).
  verifyNumber('Verify security number', 'Verificar número de seguridad'),
  markVerified('Mark as verified', 'Marcar como verificado'),
  verified('Verified', 'Verificado'),
  sendAnyway('Send anyway', 'Enviar igual'),
  cutover(
    'Messages from before end-to-end encryption were deleted on {date}',
    'Los mensajes de antes del cifrado de extremo a extremo se eliminaron el {date}',
  ),
  update('Update Duvet', 'Actualiza Duvet'),
  noE2eHere(
    "Direct messages aren't available in this app yet. Use Duvet on the web.",
    'Los mensajes directos todavía no están disponibles en esta app. Usa Duvet en la web.',
  ),
  paused(
    "Encrypted conversations are paused. Your message will be sent when they're back.",
    'Las conversaciones cifradas están en pausa. Tu mensaje se enviará cuando vuelvan.',
  ),
  unsupportedBrowser(
    "This browser can't open encrypted conversations.",
    'Este navegador no puede abrir conversaciones cifradas.',
  ),
  beforeJoining(
    "Messages from before you joined aren't on this device. Any member can share them.",
    'Los mensajes de antes de que te unieras no están en este dispositivo. Cualquier miembro puede compartirlos.',
  ),
  shared('{a} shared {range} with {b}', '{a} compartió {range} con {b}'),
  sharedBy('shared by {name}', 'compartido por {name}'),
  rangeDay('the last 24 hours', 'las últimas 24 horas'),
  rangeWeek('the last 7 days', 'los últimos 7 días'),
  rangeMonth('the last 30 days', 'los últimos 30 días'),
  rangeAll("the conversation's history", 'el historial de la conversación'),
  inactiveDevice('Not seen in 45 days', 'No visto en 45 días'),
  inactiveWarning(
    "{device} hasn't connected in over 45 days. Remove it if you don't use it.",
    '{device} no se conecta desde hace más de 45 días. Quítalo si no lo usas.',
  ),
  blocked("This conversation can't go on securely.", 'Esta conversación no puede continuar de forma segura.'),
  blockedOwner('Restart encryption', 'Reiniciar el cifrado'),
  blockedWait('Waiting for {owner} to restart it.', 'Esperando a que {owner} reinicie el cifrado.'),
  restartLeavesOut(
    'Restarting leaves out {names}, who are no longer in this conversation.',
    'Reiniciar deja fuera a {names}, que ya no están en esta conversación.',
  ),
  restartRefused("Encryption can't restart here yet.", 'El cifrado todavía no puede reiniciarse aquí.'),
  groupFull('A group can have 20 members at most.', 'Un grupo puede tener 20 miembros como máximo.'),
  membersNow('Members now: {names}', 'Miembros ahora: {names}'),
  changeUnanswered(
    'No answer came yet: Duvet tries again on its own.',
    'Todavía no llegó respuesta: Duvet lo vuelve a intentar por su cuenta.',
  ),

  /// A conversation's history shared with a member, and the offer of what another member shared (Tasks 30 and 31).
  shareHistory('Share history', 'Compartir historial'),
  shareHistoryWith('Share history with {name}', 'Compartir historial con {name}'),
  shareHistoryLine(
    '{name} gets the messages this device holds from the time you pick, marked as shared by you.',
    '{name} recibe los mensajes que este dispositivo tiene desde el momento que elijas, marcados como compartidos por ti.',
  ),
  shareHistorySend('Share', 'Compartir'),
  shareHistorySharing('Sharing…', 'Compartiendo…'),
  shareHistoryTruncated(
    'Not all of it fit: {name} gets the messages from {date} on.',
    'No cupo todo: {name} recibe los mensajes desde el {date}.',
  ),
  shareHistoryLimit(
    'You can share history 10 times an hour. Try again {when}.',
    'Puedes compartir el historial 10 veces por hora. Vuelve a intentarlo {when}.',
  ),
  shareHistoryFailed(
    "Couldn't share the history. Try again.",
    'No se pudo compartir el historial. Vuelve a intentarlo.',
  ),
  shareHistoryNoDevice(
    '{name} has no device that can receive it yet.',
    '{name} todavía no tiene un dispositivo que pueda recibirlo.',
  ),
  sharedWithYou('{a} shared {range} with you', '{a} compartió contigo {range}'),
  sharedAdd('Add to this device', 'Agregar al dispositivo'),
  sharedAddFailed(
    "Couldn't add the shared messages. Try again.",
    'No se pudieron agregar los mensajes compartidos. Vuelve a intentarlo.',
  ),
  removedDevice('This device was removed from your account.', 'Este dispositivo se quitó de tu cuenta.'),
  locked(
    'Encrypted conversations are open in another Duvet window.',
    'Las conversaciones cifradas están abiertas en otra ventana de Duvet.',
  ),

  /// The same on a phone, which has no windows: a push's engine holds the database as the app opens it (Android's).
  lockedPhone(
    'Encrypted conversations are busy on this phone. Duvet tries again on its own.',
    'Las conversaciones cifradas están ocupadas en este teléfono. Duvet lo vuelve a intentar por su cuenta.',
  ),

  /// The desktop's, whose key is in the system's keyring: Settings says when Linux has none and the key is in a file
  /// beside the database (decision 19), and a keyring that didn't open, with its button. This app never shows them.
  keyInFile(
    'This computer has no system keyring, so the key to your encrypted conversations is kept in a file that only your '
        'user can read.',
    'Esta computadora no tiene llavero del sistema, así que la clave de tus conversaciones cifradas se guarda en un archivo que solo tu usuario puede leer.',
  ),
  keyringFailed(
    "Duvet couldn't open your encrypted conversations. If your system's keyring is locked, unlock it and try again.",
    'Duvet no pudo abrir tus conversaciones cifradas. Si el llavero del sistema está bloqueado, desbloquéalo y vuelve a intentarlo.',
  ),
  tryAgain('Try again', 'Intentar de nuevo'),
  // The API serves another external sender than the one this device pinned (Ruling 32).
  serverKeyChanged(
    "Duvet's server key isn't the one this device first saw. This device keeps the first one, so a conversation that "
        "uses the new one won't open here.",
    'La clave del servidor de Duvet no es la que este dispositivo vio primero. Este dispositivo conserva la primera, así que una conversación que use la nueva no se abrirá aquí.',
  ),
  waitOwner('Waiting for {owner} to open this group', 'Esperando a que {owner} abra este grupo'),
  waitRejoin(
    "You'll be back in this conversation when another member opens it.",
    'Volverás a esta conversación cuando otro miembro la abra.',
  ),
  membersChanged(
    "This conversation's members changed since you last saw it.",
    'Los miembros de esta conversación cambiaron desde la última vez que la viste.',
  ),
  membersAccept('Open with these members', 'Abrir con estos miembros'),
  backupPaused(
    'Your encrypted backup is paused: your storage is full.',
    'Tu respaldo cifrado está en pausa: tu almacenamiento está lleno.',
  ),

  /// The encrypted backup's state, as Settings → Devices shows it, and a new device's restore (Tasks 32 and 33).
  backup('Encrypted backup', 'Respaldo cifrado'),
  backupUpToDate('Up to date', 'Al día'),
  backupUploading('Backing up…', 'Respaldando…'),
  backupRestoring('Restoring your messages: {done} of {total}', 'Restaurando tus mensajes: {done} de {total}'),
  backupTooLarge(
    'Your encrypted backup is paused: a day of messages is too large to back up.',
    'Tu respaldo cifrado está en pausa: un día de mensajes es demasiado grande para respaldarlo.',
  ),
  deviceAdded('A new device was added to your account: {name}.', 'Se agregó un dispositivo nuevo a tu cuenta: {name}.'),
  deleteDevice('Remove this device and delete its data', 'Quitar este dispositivo y borrar sus datos'),
  tooLong('Message too long', 'Mensaje muy largo'),
  editRefused("Your edit couldn't be saved for everyone.", 'Tu edición no se pudo guardar para todos.'),
  deleteRefused("Your message couldn't be deleted for everyone.", 'Tu mensaje no se pudo borrar para todos.'),
  loadingMessage('Loading message', 'Cargando mensaje'),
  notReady(
    "Encrypted conversations aren't ready on this device",
    'Las conversaciones cifradas no están listas en este dispositivo',
  ),
  tooManyWaiting(
    'Too many messages wait to be sent here: send or dismiss them first',
    'Demasiados mensajes esperan para enviarse aquí: envíalos o descártalos primero',
  ),
  fileEncrypted('Encrypted file', 'Archivo cifrado'),
  fileProgress('Downloading · {percent}%', 'Descargando · {percent}%'),
  fileAltered(
    "This file isn't the one its sender sent, so it isn't shown.",
    'Este archivo no es el que envió su remitente, así que no se muestra.',
  ),
  fileUnavailable("This file can't be shown.", 'Este archivo no se puede mostrar.'),
  fileDownloadFailed(
    "Couldn't download this file. Try again.",
    'No se pudo descargar este archivo. Vuelve a intentarlo.',
  ),
  filesGone(
    "This message's files aren't on this device any more. Dismiss it, then send them again.",
    'Los archivos de este mensaje ya no están en este dispositivo. Descártalo y vuelve a enviarlos.',
  ),
  gifFailed("The GIF couldn't be sent.", 'No se pudo enviar el GIF.'),
  fileSave('Save', 'Guardar'),
  fileSaveNamed('Save {name}', 'Guardar {name}'),
  filePlay('Play video', 'Reproducir video'),
  fileShow('Show picture', 'Mostrar imagen'),
  fileNamed('{name}: {status}', '{name}: {status}'),
  searchSplit(
    "In an encrypted conversation, pinned: and has:sticker can't be combined with words or with has:image, video or sound.",
    'En una conversación cifrada, pinned: y has:sticker no se pueden combinar con palabras ni con has:image, video o sound.',
  ),

  /// A push's notification of a message this device couldn't open in its time (Ruling 18): Android's alone.
  newMessage('New message', 'Mensaje nuevo'),

  // A new device's setup (Tasks 26 and 27): its approval by another device, and starting over.
  useCode('Use a code instead', 'Usar un código'),
  approvalCodeHint('Type the code your other device shows', 'Escribe el código que muestra tu otro dispositivo'),
  approvalAsk('Is this device yours?', '¿Este dispositivo es tuyo?'),
  approvalConfirmAfter(
    'Confirm only after your new device accepts it',
    'Confirma solo después de que tu dispositivo nuevo lo acepte',
  ),
  codeAccepted(
    'Code accepted: confirm it on your other device.',
    'Código aceptado: confírmalo en tu otro dispositivo.',
  ),
  codeMismatch("That isn't the code your other device shows.", 'Ese no es el código que muestra tu otro dispositivo.'),
  startOverWarning(
    "Starting over makes new security keys for your account. The history of your encrypted conversations can't be "
        'read any more, and your contacts will see that your keys changed.',
    'Empezar de cero crea nuevas claves de seguridad para tu cuenta. El historial de tus conversaciones cifradas ya no se podrá leer, y tus contactos verán que tus claves cambiaron.',
  );

  const Notice(this.text, this.spanish);

  /// The notice's text in English, its {names} as they are: the conventions' table word for word.
  final String text;

  /// The same in Spanish, its {names} the same.
  final String spanish;

  /// Its text in the app's language (lib/l10n): what the app shows.
  String get said => deviceL10n.localeName == 'es' ? spanish : text;

  /// Its name in both apps' table: `recovery_title`.
  String get key => name.replaceAllMapped(RegExp('[A-Z]'), (match) => '_${match[0]!.toLowerCase()}');

  /// Its text with its {names} filled from [values] in one pass: what a value holds is never read as a name.
  String fill([Map<String, String> values = const {}]) =>
      said.replaceAllMapped(RegExp(r'\{(\w+)\}'), (match) => values[match[1]] ?? match[0]!);

  /// Its text in parts, each {name} filled from [values] and marked with its name, the text between them with none: a
  /// row that draws its names apart.
  List<({String text, String? name})> parts([Map<String, String> values = const {}]) {
    final text = said;
    final parts = <({String text, String? name})>[];
    var at = 0;
    for (final match in RegExp(r'\{(\w+)\}').allMatches(text)) {
      if (match.start > at) parts.add((text: text.substring(at, match.start), name: null));
      parts.add((text: values[match[1]] ?? match[0]!, name: match[1]));
      at = match.end;
    }
    if (at < text.length) parts.add((text: text.substring(at), name: null));
    return parts;
  }
}

/// A shared history's range as the core names it (day, week, month or all) in its notices' words: «the last 7 days».
/// One the app doesn't know reads as all of it, as the desktop's.
String rangeText(String range) => switch (range) {
  'day' => Notice.rangeDay.said,
  'week' => Notice.rangeWeek.said,
  'month' => Notice.rangeMonth.said,
  _ => Notice.rangeAll.said,
};
