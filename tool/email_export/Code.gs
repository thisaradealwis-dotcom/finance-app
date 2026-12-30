/**
 * My Finance: collects finance emails into one file in your own Google Drive.
 * It can read mail, never send or delete it, and can only see Drive files it
 * made itself. Run setup() once.
 */

// Add a shop by adding its sender address to one of these lists.
var SENDERS = {
  receipt: ['support@pickme.lk', 'noreply@ipayglobal.ai'],
  bank: [
    'e-statements@sampath.lk', 'noreply@card.sampath.lk',
    'e-statement@combank.net', 'hnbcardstatement@hnb.lk', 'e-statements@hnb.lk',
    'mobilebanking@hnb.lk', 'estatement@info.nationstrust.com',
    'do-not-reply@alert.nationstrust.com'
  ],
  offer: ['digitalbanking@combankoffers.com', 'cardpromo@combank.net', 'combankqplus@combank.net']
};
var DAYS = 35;          // how far back to look
var HOUR = 20;          // daily run, 8 to 9 pm
var PER_SENDER = 60;    // newest first

var FOLDER_NAME = 'Finance Email';
var FILE_NAME = 'finance-email.json';

function setup() {
  ScriptApp.getProjectTriggers().forEach(function (t) { ScriptApp.deleteTrigger(t); });
  ScriptApp.newTrigger('collect').timeBased().everyDays(1).atHour(HOUR).create();
  collect();
}

function collect() {
  var folder = folderId_('folder', FOLDER_NAME, null);
  var pdfFolder = folderId_('statements', 'statements', folder);
  var havePdf = names_(pdfFolder);
  var messages = [];
  var counts = [];
  Object.keys(SENDERS).forEach(function (kind) {
    SENDERS[kind].forEach(function (address) {
      var found = 0;
      list_('from:' + address + ' newer_than:' + DAYS + 'd').forEach(function (id) {
        var message = Gmail.Users.Messages.get('me', id, { format: 'full' });
        var headers = message.payload.headers || [];
        var from = address_(header_(headers, 'From'));
        var subject = header_(headers, 'Subject');
        if (from !== address.toLowerCase()) return;
        var parts = parts_(message.payload, []);
        var text = body_(parts);
        // One-time codes are never copied.
        if (isOneTimeCode_(subject, text)) return;
        found++;
        var date = new Date(Number(message.internalDate));
        messages.push({
          id: id,
          kind: kind,
          from: from,
          subject: subject.slice(0, 200),
          date: Utilities.formatDate(date, 'Asia/Colombo', 'yyyy-MM-dd'),
          verified: verified_(headers),
          text: hideNumbers_(text).slice(0, kind === 'offer' ? 600 : 6000)
        });
        if (kind === 'bank') savePdfs_(id, date, from, parts, pdfFolder, havePdf);
      });
      counts.push(address + ': ' + found);
    });
  });
  var content = JSON.stringify({
    app: 'my-finance-email',
    version: 1,
    created: Utilities.formatDate(new Date(), 'Asia/Colombo', 'yyyy-MM-dd HH:mm'),
    messages: messages
  });
  saveFile_(folder, content);
  console.log('Saved ' + messages.length + ' emails.\n' + counts.join('\n'));
}

function list_(query) {
  var ids = [];
  var page = null;
  do {
    var options = { q: query, maxResults: 100 };
    if (page) options.pageToken = page;
    var reply = Gmail.Users.Messages.list('me', options);
    (reply.messages || []).forEach(function (m) { ids.push(m.id); });
    page = reply.nextPageToken;
  } while (page && ids.length < PER_SENDER);
  return ids.slice(0, PER_SENDER);
}

function header_(headers, name) {
  for (var i = 0; i < headers.length; i++) {
    if (headers[i].name.toLowerCase() === name.toLowerCase()) return headers[i].value || '';
  }
  return '';
}

function address_(from) {
  var m = from.match(/<([^<>]+)>\s*$/);
  return (m ? m[1] : from).trim().toLowerCase();
}

// Gmail writes its own result first; anything lower could be forged.
function verified_(headers) {
  var result = header_(headers, 'Authentication-Results');
  return /^\s*mx\.google\.com;/.test(result) && /\bdmarc=pass\b/.test(result);
}

function parts_(part, all) {
  all.push(part);
  (part.parts || []).forEach(function (p) { parts_(p, all); });
  return all;
}

function bytes_(data) {
  return typeof data === 'string' ? Utilities.base64DecodeWebSafe(data) : data;
}

function body_(parts) {
  function of(type) {
    return parts.filter(function (p) {
      return p.mimeType === type && !p.filename && p.body && p.body.data;
    }).map(function (p) {
      return Utilities.newBlob(bytes_(p.body.data)).getDataAsString('UTF-8');
    }).join('\n');
  }
  var html = of('text/html');
  var text = html ? fromHtml_(html) : of('text/plain');
  return text.replace(/https?:\/\/\S+/g, '').replace(/[ \t\u00a0]+/g, ' ')
    .replace(/\s*\n\s*/g, '\n').trim();
}

function fromHtml_(html) {
  return html
    .replace(/<(style|script|head)[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<\/(tr|p|div|h\d|li|table)>|<br\s*\/?>/gi, '\n')
    .replace(/<[^>]*>/g, ' ')
    .replace(/&nbsp;/gi, ' ').replace(/&amp;/gi, '&').replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>').replace(/&#39;|&apos;/gi, "'").replace(/&quot;/gi, '"');
}

function isOneTimeCode_(subject, text) {
  if (/\botp\b|one.?time|verification code|passcode|password (reset|change)|reset.{0,10}password/i.test(subject)) {
    return true;
  }
  var word = '(\\botp\\b|verification code|one.?time (password|pin|code|passcode))';
  return new RegExp(word + '[^.]{0,40}?\\b\\d{4,8}\\b', 'i').test(text) ||
    new RegExp('\\b\\d{4,8}\\b[^.]{0,20}?is your ' + word, 'i').test(text);
}

// Full card and account numbers are not needed: keep the last four digits.
function hideNumbers_(text) {
  return text.replace(/\b\d(?:[ -]?\d){11,18}\b/g, function (number) {
    return 'xxxx' + number.replace(/\D/g, '').slice(-4);
  });
}

function savePdfs_(id, date, from, parts, folder, have) {
  parts.forEach(function (part, i) {
    if (!part.filename || !/\.pdf$/i.test(part.filename) || !part.body) return;
    var name = Utilities.formatDate(date, 'Asia/Colombo', 'yyyy-MM-dd') + ' ' +
      from.split('@')[1] + ' ' + id + ' ' + i + '.pdf';
    if (have[name]) return;
    var data = part.body.data ||
      Gmail.Users.Messages.Attachments.get('me', id, part.body.attachmentId).data;
    Drive.Files.create({ name: name, parents: [folder] },
      Utilities.newBlob(bytes_(data), 'application/pdf', name));
    have[name] = true;
  });
}

/** The id of a folder this script made, making it again if it was removed. */
function folderId_(key, name, parent) {
  var store = PropertiesService.getScriptProperties();
  var id = store.getProperty(key);
  if (id && alive_(id)) return id;
  var info = { name: name, mimeType: 'application/vnd.google-apps.folder' };
  if (parent) info.parents = [parent];
  id = Drive.Files.create(info).id;
  store.setProperty(key, id);
  return id;
}

function alive_(id) {
  try {
    return !Drive.Files.get(id, { fields: 'trashed' }).trashed;
  } catch (e) {
    return false;
  }
}

function names_(folder) {
  var names = {};
  var page = null;
  do {
    var options = { q: "'" + folder + "' in parents and trashed = false",
      fields: 'nextPageToken,files(name)', pageSize: 200 };
    if (page) options.pageToken = page;
    var reply = Drive.Files.list(options);
    (reply.files || []).forEach(function (f) { names[f.name] = true; });
    page = reply.nextPageToken;
  } while (page);
  return names;
}

// The same file is rewritten each time, so there is only ever one to pick.
function saveFile_(folder, content) {
  var store = PropertiesService.getScriptProperties();
  var id = store.getProperty('file');
  var blob = Utilities.newBlob(content, 'application/json', FILE_NAME);
  if (id && alive_(id)) {
    Drive.Files.update({}, id, blob);
    return;
  }
  id = Drive.Files.create({ name: FILE_NAME, parents: [folder] }, blob).id;
  store.setProperty('file', id);
}
