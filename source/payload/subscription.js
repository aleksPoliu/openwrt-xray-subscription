'use strict';
'require view';
'require fs';
'require ui';

var URL_FILE = '/etc/xray/subscription-url.txt';
var LINKS_FILE = '/etc/xray/subscription-links.txt';
var STATE_FILE = '/etc/xray/subscription-state.txt';
var SCHEDULE_FILE = '/etc/xray/subscription-schedule.txt';
var FALLBACK_FILE = '/etc/xray/subscription-fallback.txt';
var SELECTION_FILE = '/etc/xray/subscription-selection-state.txt';
var PINGS_FILE = '/etc/xray/subscription-pings.tsv';
var HEALTH_FILE = '/etc/xray/subscription-health-state.txt';
var FAIL_OPEN_FILE = '/etc/xray/subscription-fail-open.txt';
var DIRECT_FILE = '/etc/xray/subscription-direct-state.txt';
var RUN_FILE = '/etc/xray/subscription-run.pid';
var COMMAND = '/usr/libexec/xray-subscription';
var SOFTWARE_COMMAND = '/usr/libexec/xray-software-update';

function lines(text) {
  return (text || '').split(/\r?\n/).map(function(line) {
    return line.trim();
  }).filter(Boolean);
}

function stateFrom(text) {
  return lines(text).reduce(function(state, line) {
    var index = line.indexOf('=');
    if (index > 0)
      state[line.slice(0, index)] = line.slice(index + 1);
    return state;
  }, {});
}

function linkTitle(link) {
  try {
    var u = new URL(link);
    return decodeURIComponent((u.hash || '').replace(/^#/, '')) || u.hostname;
  } catch (e) {
    return link.slice(0, 80);
  }
}

function linkKey(link) {
  var index = link.indexOf('#');
  return index >= 0 ? link.slice(index + 1) : link;
}

function displayKey(key) {
  try {
    return decodeURIComponent(key);
  } catch (e) {
    return key;
  }
}

function pingsFrom(text) {
  return (text || '').split(/\r?\n/).reduce(function(pings, line) {
    var fields = line.split('\t');
    if (fields.length >= 3)
      pings[fields[0]] = { latency: fields[1], mode: fields[2] };
    return pings;
  }, {});
}

function fallbackKeys(text) {
  return (text || '').split(/[\r\n,]+/).reduce(function(keys, key) {
    key = key.trim();
    if (key)
      keys[key] = true;
    return keys;
  }, {});
}

function fallbackTitles(linksText, keys) {
  return lines(linksText).filter(function(link) {
    return keys[linkKey(link)];
  }).map(linkTitle).join(', ');
}

function formatTime(value) {
  if (!value)
    return '';

  var date = new Date(value);
  if (isNaN(date.getTime()))
    return value.replace('T', ' ').replace(/([+-]\d\d:?\d\d|Z)$/, '');

  return date.toLocaleString('ru-RU', {
    day: '2-digit', month: '2-digit', year: 'numeric',
    hour: '2-digit', minute: '2-digit'
  });
}

function statusMessage(message) {
  if (/^Subscription is current; the fastest available server was selected\./.test(message))
    return 'Подписка актуальна. Выбран самый быстрый доступный сервер.';
  if (/^Subscription is current\. The manually selected server remains active\./.test(message))
    return 'Подписка актуальна. Выбранный вручную сервер продолжает работать.';
  if (/^Subscription was updated\. The manually selected server remains active\./.test(message))
    return 'Подписка обновлена. Выбранный вручную сервер продолжает работать.';
  if (/^Subscription (?:is current|was updated)\. The selected server failed, so a replacement was activated\./.test(message))
    return 'Выбранный сервер недоступен. Подключён подходящий доступный сервер.';
  if (/^Subscription is already current\./.test(message))
    return 'Подписка актуальна.';
  if (/^Subscription updated\./.test(message))
    return 'Подписка обновлена.';
  return message;
}

return view.extend({
  load: function() {
    return Promise.all([
      fs.read(URL_FILE).catch(function() { return ''; }),
      fs.read(LINKS_FILE).catch(function() { return ''; }),
      fs.read(STATE_FILE).catch(function() { return ''; }),
      fs.read(SCHEDULE_FILE).catch(function() { return 'off\n'; }),
      fs.read(FALLBACK_FILE).catch(function() { return ''; }),
      fs.read(SELECTION_FILE).catch(function() { return ''; }),
      fs.read(RUN_FILE).catch(function() { return ''; }),
      fs.read(PINGS_FILE).catch(function() { return ''; }),
      fs.read(HEALTH_FILE).catch(function() { return ''; }),
      fs.read(FAIL_OPEN_FILE).catch(function() { return 'on'; }),
      fs.read(DIRECT_FILE).catch(function() { return ''; }),
      fs.read('/etc/xray/software-update-settings.txt').catch(function() { return ''; }),
      fs.read('/etc/xray/software-update-state.txt').catch(function() { return ''; })
    ]);
  },

  render: function(data) {
    var updateSettings = stateFrom(data[11]);
    var softwareSummary = E('div', { class: 'xray-help', 'aria-live': 'polite' });
    var softwareVersions = E('div', { class: 'xray-software-versions' });
    var appAuto = E('input', { type: 'checkbox', id: 'xray-auto-app' });
    var podkopAuto = E('input', { type: 'checkbox', id: 'xray-auto-podkop' });
    appAuto.checked = updateSettings.auto_app === '1';
    podkopAuto.checked = updateSettings.auto_podkop === '1';
    var softwareInterval = E('select', { id: 'xray-software-interval' }, [
      E('option', { value: '1' }, [ 'Раз в день' ]),
      E('option', { value: '3' }, [ 'Раз в 3 дня' ]),
      E('option', { value: '7' }, [ 'Раз в неделю' ])
    ]);
    softwareInterval.value = updateSettings.interval || '1';
    var softwareHour = E('select', { id: 'xray-software-hour' }, Array.from({ length: 24 }, function(_, hour) {
      return E('option', { value: String(hour) }, [ String(hour).padStart(2, '0') + ':17' ]);
    }));
    softwareHour.value = updateSettings.hour || '4';
    var softwareButtons = [];
    function softwareCommand(args) {
      return fs.exec(SOFTWARE_COMMAND, args).then(function(result) {
        if (result.code !== 0)
          throw new Error((result.stderr || result.stdout || 'Не удалось запустить обновление').trim());
        return result.stdout || '';
      });
    }
    function renderSoftware(text) {
      var state = stateFrom(text);
      softwareVersions.replaceChildren(
        E('div', {}, [ E('span', { class: 'xray-status-label' }, [ 'Xray Subscription' ]),
          E('strong', {}, [ state.current_app || 'Старая установка' ]),
          E('span', { class: 'xray-help' }, [ state.latest_app ? ' · Доступна: ' + state.latest_app : '' ]) ]),
        E('div', {}, [ E('span', { class: 'xray-status-label' }, [ 'Podkop' ]),
          E('strong', {}, [ state.current_podkop || 'Не установлен' ]),
          E('span', { class: 'xray-help' }, [ state.latest_podkop ? ' · Проверенная версия: ' + state.latest_podkop : '' ]) ])
      );
      var busy = state.running === '1';
      softwareSummary.textContent = (busy ? 'Выполняется задача…' : state.result === 'running' ?
        'Предыдущая задача была прервана. Откройте журнал.' : state.message || 'Обновления ещё не проверялись.') +
        (state.checked_at ? ' Проверено: ' + formatTime(state.checked_at) : '');
      softwareButtons.forEach(function(button) { button.disabled = busy; });
      if (busy)
        setTimeout(refreshSoftware, 2000);
    }
    function refreshSoftware() {
      if (!softwareSummary.isConnected)
        return Promise.resolve();
      return softwareCommand([ 'status' ]).then(renderSoftware).catch(function(error) {
        softwareSummary.textContent = error.message;
      });
    }
    function startSoftware(task) {
      softwareButtons.forEach(function(button) { button.disabled = true; });
      softwareSummary.textContent = 'Задача запускается…';
      return softwareCommand([ 'start', task ]).then(function() {
        setTimeout(refreshSoftware, 700);
      }).catch(function(error) {
        softwareButtons.forEach(function(button) { button.disabled = false; });
        softwareSummary.textContent = error.message;
      });
    }
    function saveSoftware() {
      return softwareCommand([ 'configure', appAuto.checked ? '1' : '0', podkopAuto.checked ? '1' : '0',
        softwareInterval.value, softwareHour.value ]).then(function() {
        softwareSummary.textContent = 'Расписание сохранено. Время указано по часам роутера.';
      }).catch(function(error) { softwareSummary.textContent = error.message; });
    }
    function showSoftwareLog() {
      return fs.read('/etc/xray/software-update.log').catch(function() { return 'Журнал пока пуст.'; }).then(function(text) {
        ui.showModal('Журнал обновлений', [ E('pre', { style: 'max-height:55vh; overflow:auto; white-space:pre-wrap;' }, [ text ]),
          E('button', { class: 'btn', click: ui.hideModal }, [ 'Закрыть' ]) ]);
      });
    }
    function softwareButton(label, action, style) {
      var button = E('button', { class: 'btn cbi-button ' + (style || 'cbi-button-action'),
        click: ui.createHandlerFn(this, action) }, [ label ]);
      softwareButtons.push(button);
      return button;
    }
    renderSoftware(data[12]);
    setTimeout(refreshSoftware, 500);
    var urlInput = E('input', {
      type: 'url',
      id: 'xray-subscription-url',
      style: 'width:100%; box-sizing:border-box;',
      placeholder: 'https://provider.example/subscription',
      value: (data[0] || '').trim()
    });
    var schedule = E('select', { id: 'xray-subscription-schedule' }, [
      E('option', { value: 'off' }, [ 'Выключено' ]),
      E('option', { value: '10m' }, [ 'Каждые 10 минут' ]),
      E('option', { value: '30m' }, [ 'Каждые 30 минут' ]),
      E('option', { value: '1h' }, [ 'Каждый час' ]),
      E('option', { value: '6h' }, [ 'Каждые 6 часов' ]),
      E('option', { value: '12h' }, [ 'Каждые 12 часов' ]),
      E('option', { value: '24h' }, [ 'Раз в сутки' ])
    ]);
    var savedSchedule = (data[3] || 'off').trim() || 'off';
    var legacySchedules = { '6': '6h', '12': '12h', '24': '24h' };
    schedule.value = legacySchedules[savedSchedule] || savedSchedule;
    var failOpen = E('select', { id: 'xray-subscription-fail-open' }, [
      E('option', { value: 'on' }, [ 'Напрямую без VPN' ]),
      E('option', { value: 'off' }, [ 'Блокировать трафик' ])
    ]);
    failOpen.value = (data[9] || 'on').trim() === 'off' ? 'off' : 'on';

    var serverSelect = E('select', {
      id: 'xray-subscription-server',
      style: 'display:none;'
    });
    var fallbackList = E('div', {
      id: 'xray-subscription-fallback',
      class: 'xray-fallback-list'
    });
    var fallbackChecks = [];
    var status = E('div', { class: 'xray-status' });
    var pingBody = E('tbody');
    var currentState = {};

    function notify(message, level) {
      ui.addNotification(null, E('p', {}, [ message ]), level || 'info');
    }

    function renderServers(text, fallbackValue, activeKey) {
      var reserved = fallbackKeys(fallbackValue);
      serverSelect.innerHTML = '';
      fallbackList.innerHTML = '';
      fallbackChecks = [];
      lines(text).forEach(function(link, index) {
        serverSelect.appendChild(E('option', { value: String(index + 1) }, [
          String(index + 1) + '. ' + linkTitle(link)
        ]));
        var check = E('input', { type: 'checkbox', value: String(index + 1) });
        check.checked = !!reserved[linkKey(link)];
        fallbackChecks.push(check);
        fallbackList.appendChild(E('label', { class: 'xray-fallback-option' }, [
          check,
          E('span', { class: 'xray-fallback-index' }, [ String(index + 1) ]),
          E('span', { class: 'xray-fallback-name' }, [ linkTitle(link) ])
        ]));
        if (activeKey && linkKey(link) === activeKey)
          serverSelect.value = String(index + 1);
      });
      if (!serverSelect.options.length) {
        serverSelect.appendChild(E('option', { value: '' }, [ 'Серверы ещё не загружены' ]));
        fallbackList.appendChild(E('div', { class: 'xray-fallback-empty' }, [ 'Серверы ещё не загружены' ]));
      }
    }

    function renderStatus(text, linksText) {
      var state = stateFrom(text);
      currentState = state;
      var message = statusMessage(state.message || 'Вставьте ссылку подписки и нажмите «Обновить сейчас».');
      var details = [];

      function detail(label, value) {
        if (value)
          details.push(E('div', { class: 'xray-status-item' }, [
            E('span', { class: 'xray-status-label' }, [ label ]),
            E('strong', {}, [ value ])
          ]));
      }

      var connectionStatus = 'Нет данных';
      var isDirect = state.traffic_mode === 'direct';
      if (isDirect) {
        connectionStatus = 'Напрямую без VPN';
        message = 'VPN недоступен. Интернет работает напрямую через провайдера.';
      } else if (state.active_status === 'offline')
        connectionStatus = 'Недоступен';
      else if (state.selection_role === 'fallback' || state.selection_mode === 'fallback')
        connectionStatus = 'Резерв';
      else if (state.active_status === 'online')
        connectionStatus = 'Работает';

      detail('Активный сервер', isDirect ? 'Без VPN' : state.active_server ? displayKey(state.active_server) : 'Не выбран');
      detail('Задержка', isDirect ? '—' : state.latency_ms ? state.latency_ms + ' мс' : state.active_latency_ms ? state.active_latency_ms + ' мс' : 'Нет данных');
      detail('Состояние', connectionStatus);
      detail('Выбор', state.selection_mode === 'manual' ? 'Вручную' : 'Автоматически');
      detail('Обновлено', formatTime(state.updated_at));
      detail('Серверов в подписке', state.links);
      if (state.selection_running === '1') {
        message = 'Идёт проверка серверов. Текущий Xray продолжает работать.';
        setTimeout(refresh, 2500);
      }
      status.replaceChildren(
        E('div', { class: 'xray-status-title' }, [ message ]),
        E('div', { class: 'xray-status-grid' }, details)
      );
    }

    function renderPings(linksText, pingsText, fallbackValue) {
      var pings = pingsFrom(pingsText);
      var reserved = fallbackKeys(fallbackValue);
      pingBody.innerHTML = '';

      lines(linksText).forEach(function(link, index) {
        var key = linkKey(link);
        var result = pings[key];
        var latency = 'Нет данных';
        var role = 'Основной';

        if (result)
          latency = result.latency === '-' ? 'Недоступен' : result.latency + ' мс';
        else if (reserved[key])
          latency = 'Не проверяется';

        if (key === currentState.active_server)
          role = currentState.traffic_mode === 'direct' ? 'Последний VPN' : 'Активный';
        else if (reserved[key])
          role = 'Резерв';

        var selected = serverSelect.value === String(index + 1);
        var chooser = E('input', { type: 'radio', name: 'xray-selected-server', value: String(index + 1) });
        chooser.checked = selected;
        chooser.addEventListener('change', function(event) {
          serverSelect.value = event.currentTarget.value;
          Array.prototype.forEach.call(pingBody.children, function(row) {
            row.classList.remove('xray-server-selected');
          });
          event.currentTarget.closest('tr').classList.add('xray-server-selected');
        });

        pingBody.appendChild(E('tr', { class: selected ? 'xray-server-selected' : '' }, [
          E('td', { class: 'xray-choose' }, [ chooser ]),
          E('td', { class: 'xray-number' }, [ String(index + 1) ]),
          E('td', { class: 'xray-server-name' }, [ linkTitle(link) ]),
          E('td', { class: 'xray-latency' }, [ latency ]),
          E('td', { class: 'xray-role' }, [ role ])
        ]));
      });
    }

    function command(args) {
      return fs.exec(COMMAND, args).then(function(result) {
        if (result.code !== 0)
          throw new Error((result.stderr || result.stdout || 'Command failed').trim());
        return result.stdout || '';
      });
    }

    function refresh() {
      return Promise.all([
        fs.read(LINKS_FILE).catch(function() { return ''; }),
        fs.read(FALLBACK_FILE).catch(function() { return ''; }),
        command([ 'status' ]),
        fs.read(PINGS_FILE).catch(function() { return ''; })
      ]).then(function(values) {
        renderStatus(values[2], values[0]);
        renderServers(values[0], (values[1] || '').trim(), currentState.active_server);
        renderPings(values[0], values[3], (values[1] || '').trim());
      });
    }

    function persistSettings() {
      var url = urlInput.value.trim();
      if (url && !/^https?:\/\//i.test(url)) {
        return Promise.reject(new Error('Ссылка должна начинаться с http:// или https://'));
      }

      return Promise.all([
        fs.write(URL_FILE, url + '\n'),
        fs.write(SCHEDULE_FILE, schedule.value + '\n'),
        fs.write(FAIL_OPEN_FILE, failOpen.value + '\n')
      ]).then(function() {
        return command([ 'cron' ]);
      }).then(function() {
        return command([ 'traffic-policy' ]);
      });
    }

    function saveSettings() {
      return persistSettings().then(function(message) {
        notify(message || 'Настройки подписки сохранены.');
      }).catch(function(error) {
        notify(error.message, 'danger');
      });
    }

    function updateNow() {
      return persistSettings().then(function() {
        return command([ 'start-update' ]);
      }).then(function(message) {
        notify(message || 'Подписка обновлена.');
        return refresh();
      }).catch(function(error) {
        notify(error.message, 'danger');
      });
    }

    function activateSelected() {
      if (!serverSelect.value) {
        notify('Сначала обнови подписку и выбери сервер.', 'danger');
        return Promise.resolve();
      }

      return command([ 'activate', serverSelect.value ]).then(function(message) {
        notify(message || 'Сервер активирован.');
        return refresh();
      }).catch(function(error) {
        notify(error.message, 'danger');
      });
    }

    function saveFallback() {
      var indexes = fallbackChecks.filter(function(check) {
        return check.checked;
      }).map(function(check) {
        return check.value;
      }).join(',');

      return command([ 'fallback', indexes || 'off' ]).then(function(message) {
        notify(message || 'Резервные серверы сохранены.');
        return refresh();
      }).catch(function(error) {
        notify(error.message, 'danger');
      });
    }

    function selectBest() {
      return command([ 'start-select-best' ]).then(function(message) {
        notify(message || 'Выбран лучший сервер.');
        return refresh();
      }).catch(function(error) {
        notify(error.message, 'danger');
      });
    }

    renderStatus((data[2] || '') + '\n' + (data[5] || '') + '\n' + (data[8] || '') + '\n' + (data[10] || '') + '\nfallback_servers=' + lines(data[4]).join(',') + '\nselection_running=' + (data[6] ? '1' : '0'), data[1]);
    renderServers(data[1], (data[4] || '').trim(), currentState.active_server);
    renderPings(data[1], data[7], (data[4] || '').trim());

    return E('div', { class: 'xray-subscription' }, [
      E('style', {}, [
        '.xray-subscription { max-width: 1360px; color: #1e293b; font-size: 15px; }',
        '.xray-subscription h2 { margin: 0; font-size: 31px; line-height: 1.15; }',
        '.xray-subtitle { margin: 5px 0 24px; color: #64748b; font-size: 18px; }',
        '.xray-subscription h3 { margin: 0; font-size: 17px; line-height: 1.3; }',
        '.xray-settings, .xray-panel { border: 1px solid #d6e0eb; border-radius: 7px; background: #fff; }',
        '.xray-settings { display: grid; grid-template-columns: minmax(240px, 1.4fr) minmax(160px, .8fr) minmax(160px, .8fr) auto; gap: 14px; align-items: end; margin-bottom: 18px; padding: 18px; }',
        '.xray-field label { display: block; margin-bottom: 7px; font-weight: 700; color: #334155; }',
        '.xray-field input, .xray-field select { box-sizing: border-box; width: 100%; min-height: 40px; font-size: 15px; }',
        '.xray-actions { display: flex; gap: 8px; flex-wrap: wrap; }',
        '.xray-subscription .btn { min-height: 40px; padding: 0 15px; font-size: 14px; font-weight: 700; }',
        '.xray-status { margin-bottom: 18px; border: 1px solid #a9c9eb; border-radius: 7px; background: #f6faff; box-shadow: inset 4px 0 0 #1265c5; }',
        '.xray-status-title { padding: 13px 17px; font-size: 16px; font-weight: 700; color: #15518e; }',
        '.xray-status-grid { display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); border-top: 1px solid #cbdcf0; }',
        '.xray-status-item { min-width: 0; padding: 13px 17px; border-right: 1px solid #d7e5f4; }',
        '.xray-status-item:last-child { border-right: 0; }',
        '.xray-status-label { display: block; margin-bottom: 5px; font-size: 13px; color: #64748b; }',
        '.xray-status-item strong { display: block; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 16px; color: #1e3a5f; }',
        '.xray-layout { display: grid; grid-template-columns: minmax(0, 1.8fr) minmax(280px, .9fr); gap: 18px; align-items: start; }',
        '.xray-panel-head { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 15px 17px; border-bottom: 1px solid #d6e0eb; }',
        '.xray-panel-body { padding: 16px 17px; }',
        '.xray-server-toolbar { display: flex; gap: 8px; flex-wrap: wrap; padding: 14px 17px; border-top: 1px solid #d6e0eb; }',
        '.xray-subscription .table { width: 100%; margin: 0; table-layout: fixed; border-collapse: collapse; }',
        '.xray-subscription .table th { padding: 12px 10px; border-bottom: 1px solid #d6e0eb; color: #475569; font-size: 13px; font-weight: 700; text-align: left; }',
        '.xray-subscription .table td { padding: 12px 10px; border-bottom: 1px solid #e5edf5; vertical-align: middle; font-size: 15px; text-align: left; }',
        '.xray-subscription .table tbody tr:last-child td { border-bottom: 0; }',
        '.xray-subscription .table tbody tr.xray-server-selected { background: #f0f7ff; box-shadow: inset 4px 0 0 #1473d4; }',
        '.xray-choose { width: 32px; } .xray-choose input { margin: 0; }',
        '.xray-number { width: 45px; color: #64748b; }',
        '.xray-server-name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: 600; }',
        '.xray-subscription td.xray-latency, .xray-subscription td.xray-role { width: 110px; overflow-wrap: anywhere; white-space: normal; line-height: 1.25; }',
        '.xray-subscription th.xray-latency, .xray-subscription th.xray-role { width: 110px; white-space: nowrap; }',
        '.xray-subscription .xray-fallback-list { max-height: 318px; overflow-y: auto; border: 1px solid #d6e0eb; border-radius: 5px; background: #fff; }',
        '.xray-subscription .xray-fallback-option { display: flex; align-items: center; gap: 9px; min-height: 39px; margin: 0 !important; padding: 0 11px; border-bottom: 1px solid #e5edf5; cursor: pointer; font-weight: 400 !important; color: #334155 !important; }',
        '.xray-subscription .xray-fallback-option:last-child { border-bottom: 0; }',
        '.xray-subscription .xray-fallback-option:hover { background: #f6faff; }',
        '.xray-subscription .xray-fallback-option input { min-height: 0 !important; margin: 0; }',
        '.xray-fallback-index { width: 18px; color: #64748b; } .xray-fallback-name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }',
        '.xray-fallback-empty { padding: 10px 12px; color: #64748b; }',
        '.xray-help { margin: 10px 0 14px; color: #64748b; font-size: 13px; line-height: 1.45; }',
        '.xray-software { margin-top: 24px; padding-top: 20px; border-top: 1px solid #d6e0eb; }',
        '.xray-software-versions { display: flex; flex-wrap: wrap; gap: 20px 50px; margin: 16px 0; }',
        '.xray-software-controls { display: flex; flex-wrap: wrap; gap: 16px 24px; align-items: end; margin: 16px 0; }',
        '.xray-software-switch { display: flex; gap: 9px; align-items: center; min-height: 40px; margin: 0; color: #334155; font-weight: 600; }',
        '.xray-software-switch input { margin: 0; }',
        '@media (max-width: 900px) { .xray-settings { grid-template-columns: 1fr 1fr; } .xray-actions { grid-column: 1 / -1; } .xray-layout { grid-template-columns: 1fr; } .xray-status-grid { grid-template-columns: repeat(3, minmax(0, 1fr)); } }',
        '@media (max-width: 600px) { .xray-subscription h2 { font-size: 26px; } .xray-subtitle { font-size: 16px; } .xray-settings { grid-template-columns: 1fr; padding: 14px; } .xray-actions { grid-column: auto; } .xray-status-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); } .xray-status-item { padding: 11px 13px; border-bottom: 1px solid #d7e5f4; } .xray-status-item strong { font-size: 14px; } .xray-subscription .table th, .xray-subscription .table td { padding: 10px 6px; font-size: 13px; } .xray-latency { width: 82px; } .xray-role { width: 76px; } .xray-number { width: 28px; } }'
      ].join('\n')),
      E('h2', {}, [ 'Подписка Xray' ]),
      E('div', { class: 'xray-subtitle' }, [ 'Управление серверами' ]),
      E('div', { class: 'xray-settings' }, [
        E('div', { class: 'xray-field' }, [
          E('label', { for: 'xray-subscription-url' }, [ 'Ссылка на подписку' ]),
          urlInput
        ]),
        E('div', { class: 'xray-field' }, [
          E('label', { for: 'xray-subscription-schedule' }, [ 'Проверка и обновление' ]),
          schedule
        ]),
        E('div', { class: 'xray-field' }, [
          E('label', { for: 'xray-subscription-fail-open' }, [ 'Если VPN недоступен' ]),
          failOpen
        ]),
        E('div', { class: 'xray-actions' }, [
          E('button', { class: 'btn cbi-button cbi-button-save', click: ui.createHandlerFn(this, saveSettings) }, [ 'Сохранить' ]),
          E('button', { class: 'btn cbi-button cbi-button-apply', click: ui.createHandlerFn(this, updateNow) }, [ 'Обновить' ])
        ])
      ]),
      status,
      E('div', { class: 'xray-layout' }, [
        E('div', { class: 'xray-panel' }, [
          E('div', { class: 'xray-panel-head' }, [
            E('h3', {}, [ 'Серверы в подписке' ])
          ]),
          E('table', { class: 'table' }, [
            E('thead', {}, [ E('tr', {}, [
              E('th', { class: 'xray-choose' }, [ '' ]),
              E('th', { class: 'xray-number' }, [ '№' ]),
              E('th', {}, [ 'Сервер' ]),
              E('th', { class: 'xray-latency' }, [ 'Задержка' ]),
              E('th', { class: 'xray-role' }, [ 'Статус' ])
            ]) ]),
            pingBody
          ]),
          E('div', { class: 'xray-server-toolbar' }, [
            E('button', { class: 'btn cbi-button cbi-button-apply', click: ui.createHandlerFn(this, activateSelected) }, [ 'Подключить вручную' ]),
            E('button', { class: 'btn cbi-button cbi-button-action', click: ui.createHandlerFn(this, selectBest) }, [ 'Выбрать лучший автоматически' ])
          ])
        ]),
        E('div', { class: 'xray-panel' }, [
          E('div', { class: 'xray-panel-head' }, [
            E('h3', {}, [ 'Резервные серверы' ])
          ]),
          E('div', { class: 'xray-panel-body' }, [
            fallbackList,
            E('div', { class: 'xray-help' }, [ 'Отметьте серверы, которые будут использоваться только когда все основные недоступны.' ]),
            E('button', { class: 'btn cbi-button cbi-button-save', click: ui.createHandlerFn(this, saveFallback) }, [ 'Сохранить резервы' ])
          ])
        ])
      ]),
      E('section', { class: 'xray-software' }, [
        E('h3', {}, [ 'Обновления программы' ]),
        E('p', { class: 'xray-help' }, [ 'Обновляются наша страница и логика, а также Podkop по отдельному разрешению. Версия OpenWrt и ядро Xray остаются прежними. Перед установкой сохраняется резервная копия настроек. При обновлении Podkop возможен короткий перерыв связи.' ]),
        softwareVersions,
        E('div', { class: 'xray-software-controls' }, [
          E('label', { class: 'xray-software-switch', for: 'xray-auto-app' }, [ appAuto, 'Автообновление нашей программы' ]),
          E('label', { class: 'xray-software-switch', for: 'xray-auto-podkop' }, [ podkopAuto, 'Автообновление Podkop' ]),
          E('div', { class: 'xray-field' }, [ E('label', { for: 'xray-software-interval' }, [ 'Периодичность' ]), softwareInterval ]),
          E('div', { class: 'xray-field' }, [ E('label', { for: 'xray-software-hour' }, [ 'Время роутера' ]), softwareHour ])
        ]),
        E('div', { class: 'xray-actions' }, [
          softwareButton('Сохранить расписание', saveSoftware, 'cbi-button-save'),
          softwareButton('Проверить обновления', function() { return startSoftware('check'); }),
          softwareButton('Обновить приложение', function() { return startSoftware('install-app'); }, 'cbi-button-apply'),
          softwareButton('Обновить Podkop', function() { return startSoftware('install-podkop'); }),
          softwareButton('Журнал', showSoftwareLog)
        ]),
        softwareSummary
      ])
    ]);
  },

  handleSaveApply: null,
  handleSave: null,
  handleReset: null
});
