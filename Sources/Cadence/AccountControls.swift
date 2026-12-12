// These controls run in WebKit's isolated world. Each step may wait for
// rendered controls, but returns immediately once it has clicked one.
enum AccountControls {
  static let editLabels = #"["修改播放列表","编辑播放列表","編輯播放清單","Edit playlist"]"#

  static let script = """
    if (location.origin !== 'https://music.youtube.com') return 'unavailable';
    const find = (node, selector) => node?.querySelector(selector);
    const visible = node => node?.getClientRects().length && getComputedStyle(node).visibility !== 'hidden';
    const shown = (node, selector) => [...(node?.querySelectorAll(selector) || [])].filter(visible);
    const text = node => node?.innerText.trim();
    const named = (node, names) => shown(node, 'button').filter(button =>
      names.includes(button.getAttribute('aria-label') || text(button)));
    const click = matches => {
      if (matches.length > 1) return 'ambiguous';
      if (!matches[0] || matches[0].disabled || matches[0].getAttribute('aria-disabled') === 'true') return null;
      matches[0].click();
      return 'done';
    };
    const nav = find(document, 'ytmusic-nav-bar');
    if (visible(find(nav, 'a[href*="/ServiceLogin"], a[href*="/signin"]'))) return 'signedOut';
    if (!shown(nav, 'ytmusic-settings-button img, #avatar-btn img, #avatar img').length) return null;
    const {action, video, title, value, replacement} = command;
    const url = new URL(location.href);
    const expected = new URL(target);
    const verifying = step === 'verify';
    const root = find(document, 'ytmusic-browse-response');
    const header = shown(root, 'ytmusic-responsive-header-renderer, ytmusic-detail-header-renderer')[0];
    const heading = text(find(header, '.title'));
    const list = url.searchParams.get('list');
    const modal = selector => shown(document, selector)[0];
    const form = modal('ytmusic-playlist-form');
    const isPrivate = name => ['私享', '私人', 'Private'].includes(name);
    if (verifying && action === 'create') {
      if (url.pathname !== '/playlist' || !list || heading !== title) return null;
      const privacy = header.innerText.split(/[\\n•·]/).some(part => isPrivate(part.trim()));
      return privacy ? 'done' : null;
    }
    if (verifying && action === 'delete') {
      if (url.pathname !== '/library/playlists' || modal('yt-confirm-dialog-renderer')) return null;
      const anchors = shown(root, 'a[href*="playlist?list="]');
      if (!anchors.length && !shown(root, 'ytmusic-grid-renderer .title a[href="#"], ytmusic-message-renderer').length)
        return null;
      return anchors.some(a => new URL(a.href).searchParams.get('list') === expected.searchParams.get('list'))
        ? null : 'done';
    }
    if (url.pathname !== expected.pathname || (expected.pathname !== '/watch' && list !== expected.searchParams.get('list'))
        || url.searchParams.get('v') !== expected.searchParams.get('v')) return 'unavailable';
    const bar = find(document, 'ytmusic-player-bar');
    if (expected.pathname === '/watch' && (!visible(bar) || url.searchParams.get('v') !== video)) return null;
    if (expected.pathname === '/playlist') {
      if (!list) return 'unavailable';
      if (!heading) return null;
      if (verifying && action === 'rename') return !form && heading === replacement ? 'done' : null;
      if (heading !== title) return 'unavailable';
      if (step === 'ready' && !named(header, \(editLabels)).length) return 'notEditable';
    }
    if (step === 'ready') return 'done';
    const more = node => click(named(node, ['操作菜单', '操作選單', '更多動作', 'More actions', 'Action menu']));
    const item = (selector, labels) => click(shown(document, selector).filter(e => labels.includes(text(e))));
    const navigation = labels => item('ytmusic-menu-navigation-item-renderer', labels);
    \(rating)
    \(add)
    \(remove)
    \(delete)
    \(playlistForm)
    return 'unavailable';
    """

  private static let rating = """
    if (action === 'rate') {
      const buttons = find(bar, 'ytmusic-like-button-renderer');
      const up = find(buttons, '#button-shape-like button');
      const down = find(buttons, '#button-shape-dislike button');
      if (![up,down].every(b => visible(b) && ['true','false'].includes(b.getAttribute('aria-pressed'))))
        return null;
      const current = up.getAttribute('aria-pressed') === 'true' ? 'like'
        : down.getAttribute('aria-pressed') === 'true' ? 'dislike' : 'neutral';
      if (current === value) return 'done';
      if (verifying) return null;
      return click([(value === 'neutral' ? current : value) === 'like' ? up : down]);
    }
    """

  private static let add = """
    if (action === 'add') {
      if (step === 'menu') return click(shown(bar, 'ytmusic-menu-renderer button'));
      if (step === 'choose') return navigation(['保存到播放列表','儲存至播放清單','Save to playlist']);
      const picker = modal('ytmusic-add-to-playlist-renderer');
      if (verifying) {
        if (modal('yt-confirm-dialog-renderer')) return 'unconfirmed';
        const toast = shown(document, 'tp-yt-paper-toast, ytmusic-notification-action-renderer');
        const saved = toast.some(e => {
          const message = text(e) || '';
          return message.includes(title) && /^(已保存|已添加|已儲存|已加入|Added to |Saved to )/i.test(message);
        });
        return !picker && saved ? 'done' : null;
      }
      if (!picker) return null;
      const choices = shown(picker, 'ytmusic-playlist-add-to-option-renderer');
      const name = node => text(find(node, '#title'));
      if (step === 'options') {
        if (!choices.length) return shown(picker, 'ytmusic-message-renderer').length ? 'noPlaylists' : null;
        if (choices.length > 500) return 'unavailable';
        return choices.map(name).filter(Boolean);
      }
      if (!title) return 'unavailable';
      const match = choices.filter(e => name(e) === title);
      if (match.length !== 1) return 'ambiguous';
      return click(shown(match[0], 'button'));
    }
    """

  private static let remove = """
    if (action === 'remove') {
      const shelf = find(root, 'ytmusic-playlist-shelf-renderer');
      const rows = shown(shelf, 'ytmusic-responsive-list-item-renderer');
      const matches = rows.filter(row => {
        const song = find(row, '.title a[href*="watch?"]');
        if (!song) return false;
        const link = new URL(song.href);
        return link.origin === location.origin && link.pathname === '/watch' && link.searchParams.get('v') === video;
      });
      if (verifying) {
        const loaded = rows.length || shown(root, 'ytmusic-message-renderer').length;
        return loaded && !matches.length ? 'done' : null;
      }
      if (matches.length > 1) return 'ambiguous';
      if (!matches.length) {
        rows.at(-1)?.scrollIntoView({block:'start'});
        return null;
      }
      if (step === 'menu') return more(matches[0]);
      return item('ytmusic-menu-service-item-renderer',
        ['从播放列表中移除','從播放清單中移除','Remove from playlist']);
    }
    """

  private static let delete = """
    if (action === 'delete') {
      if (step === 'menu') return more(header);
      const labels = ['删除播放列表','刪除播放清單','Delete playlist'];
      if (step === 'choose') return navigation(labels);
      const dialog = modal('yt-confirm-dialog-renderer');
      if (!dialog) return null;
      if (!labels.some(label => text(dialog).startsWith(label))) return 'unavailable';
      return click(named(dialog, ['删除','刪除','Delete']));
    }
    """

  private static let playlistForm = """
    if (action === 'create' || action === 'rename') {
      const creating = action === 'create';
      if (step === 'menu') {
        if (!creating) return click(named(header, \(editLabels)));
        const names = ['新建播放列表','新增播放清單','New playlist'];
        return click(shown(root, 'ytmusic-grid-renderer ytmusic-two-row-item-renderer .title a[href="#"]')
          .filter(a => names.includes(text(a))));
      }
      if (!form) return null;
      const input = find(form, '#title-input input');
      const next = creating ? title : replacement;
      if (!visible(input) || !next) return null;
      if (step === 'form') {
        if (!creating && input.value !== title) return 'unavailable';
        if (creating && shown(root, '.title').some(e => text(e) === next)) return 'duplicate';
        const trigger = shown(form, '#dropdown-trigger');
        if (creating && trigger.length !== 1) return 'privacy';
        input.value = next;
        input.dispatchEvent(new Event('input',{bubbles:true}));
        input.dispatchEvent(new Event('change',{bubbles:true}));
        return creating ? click(trigger) : 'done';
      }
      if (input.value !== next) return 'unavailable';
      if (creating) {
        const privateOption = node => isPrivate(find(node, 'yt-formatted-string')?.textContent.trim());
        if (step === 'privacy') return click(shown(form, 'ytmusic-dropdown-item-renderer').filter(privateOption));
        const selected = form.querySelectorAll('ytmusic-dropdown-item-renderer[aria-selected="true"]');
        const choice = find(form, 'ytmusic-dropdown-renderer input')?.value;
        if (selected.length !== 1 || !privateOption(selected[0]) || !isPrivate(choice)) return 'privacy';
      }
      const labels = creating ? ['创建','建立','Create'] : ['保存','储存','儲存','Save'];
      return click(named(form, labels));
    }
    """
}
