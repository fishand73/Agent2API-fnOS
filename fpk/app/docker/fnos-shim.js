(function () {
  var PREFIX = '/app/agent2api';
  if (!window.location || !window.location.pathname) return;
  if (
    window.location.pathname !== PREFIX &&
    window.location.pathname.indexOf(PREFIX + '/') !== 0
  ) {
    return;
  }

  function rewritePath(input) {
    if (typeof input !== 'string' || !input) return input;
    if (
      input.charAt(0) === '/' &&
      input.indexOf('//') !== 0 &&
      input !== PREFIX &&
      input.indexOf(PREFIX + '/') !== 0
    ) {
      return PREFIX + input;
    }
    return input;
  }

  function rewriteSameOriginUrl(urlStr) {
    if (typeof urlStr !== 'string' || !urlStr) return urlStr;
    if (urlStr.charAt(0) === '/') {
      return rewritePath(urlStr);
    }
    try {
      var parsed = new URL(urlStr, window.location.href);
      if (parsed.origin === window.location.origin) {
        var nextPath = rewritePath(parsed.pathname);
        if (nextPath !== parsed.pathname) {
          parsed.pathname = nextPath;
          return parsed.toString();
        }
      }
    } catch (_) {
      // Ignore non-URL strings
    }
    return urlStr;
  }

  // 1. Patch window.fetch
  if (typeof window.fetch === 'function') {
    var origFetch = window.fetch;
    window.fetch = function (input, init) {
      if (typeof input === 'string') {
        input = rewriteSameOriginUrl(input);
      } else if (typeof URL !== 'undefined' && input instanceof URL) {
        input = new URL(rewriteSameOriginUrl(input.toString()));
      } else if (typeof Request !== 'undefined' && input instanceof Request) {
        var rewrittenReqUrl = rewriteSameOriginUrl(input.url);
        if (rewrittenReqUrl !== input.url) {
          input = new Request(rewrittenReqUrl, input);
        }
      }
      return origFetch.call(this, input, init);
    };
  }

  // 2. Patch XMLHttpRequest.prototype.open
  if (typeof XMLHttpRequest !== 'undefined' && XMLHttpRequest.prototype) {
    var origOpen = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url) {
      var args = Array.prototype.slice.call(arguments);
      if (typeof url === 'string') {
        args[1] = rewriteSameOriginUrl(url);
      } else if (typeof URL !== 'undefined' && url instanceof URL) {
        args[1] = new URL(rewriteSameOriginUrl(url.toString()));
      }
      return origOpen.apply(this, args);
    };
  }

  // 3. Patch EventSource (SSE: /api/panel/events)
  if (typeof window.EventSource === 'function') {
    var OrigEventSource = window.EventSource;
    function PatchedEventSource(url, eventSourceInitDict) {
      var target = typeof url === 'string' ? rewriteSameOriginUrl(url) : url;
      if (arguments.length > 1) {
        return new OrigEventSource(target, eventSourceInitDict);
      }
      return new OrigEventSource(target);
    }
    PatchedEventSource.prototype = OrigEventSource.prototype;
    PatchedEventSource.CONNECTING = OrigEventSource.CONNECTING;
    PatchedEventSource.OPEN = OrigEventSource.OPEN;
    PatchedEventSource.CLOSED = OrigEventSource.CLOSED;
    window.EventSource = PatchedEventSource;
  }

  // 4. Patch WebSocket
  if (typeof window.WebSocket === 'function') {
    var OrigWebSocket = window.WebSocket;
    function PatchedWebSocket(url, protocols) {
      var target = url;
      if (typeof url === 'string') {
        try {
          var parsed = new URL(url, window.location.href);
          if (parsed.host === window.location.host) {
            parsed.pathname = rewritePath(parsed.pathname);
            target = parsed.toString();
          }
        } catch (_) {}
      }
      if (arguments.length > 1) {
        return new OrigWebSocket(target, protocols);
      }
      return new OrigWebSocket(target);
    }
    PatchedWebSocket.prototype = OrigWebSocket.prototype;
    PatchedWebSocket.CONNECTING = OrigWebSocket.CONNECTING;
    PatchedWebSocket.OPEN = OrigWebSocket.OPEN;
    PatchedWebSocket.CLOSING = OrigWebSocket.CLOSING;
    PatchedWebSocket.CLOSED = OrigWebSocket.CLOSED;
    window.WebSocket = PatchedWebSocket;
  }

  // 5. Patch History API so client-side routes stay under /app/agent2api
  if (window.history) {
    var origPushState = window.history.pushState;
    var origReplaceState = window.history.replaceState;
    if (typeof origPushState === 'function') {
      window.history.pushState = function (state, title, url) {
        if (typeof url === 'string') {
          url = rewriteSameOriginUrl(url);
        }
        return origPushState.call(this, state, title, url);
      };
    }
    if (typeof origReplaceState === 'function') {
      window.history.replaceState = function (state, title, url) {
        if (typeof url === 'string') {
          url = rewriteSameOriginUrl(url);
        }
        return origReplaceState.call(this, state, title, url);
      };
    }
  }

  // 6. Intercept full-page navigations (e.g. login redirect to "/" -> stays in /app/agent2api/)
  // 6a. Modern Navigation API (Chrome / Edge / Chromium)
  if (window.navigation && typeof window.navigation.addEventListener === 'function') {
    window.navigation.addEventListener('navigate', function (event) {
      try {
        if (!event || !event.cancelable || !event.destination || !event.destination.url) return;
        var dest = new URL(event.destination.url);
        if (dest.origin !== window.location.origin) return;
        var fixedPath = rewritePath(dest.pathname);
        if (fixedPath !== dest.pathname) {
          dest.pathname = fixedPath;
          event.preventDefault();
          if (event.navigationType === 'replace') {
            window.location.replace(dest.toString());
          } else {
            window.location.assign(dest.toString());
          }
        }
      } catch (_) {}
    });
  }

  // 6b. Fallback for Location.prototype.assign / replace where configurable
  try {
    if (typeof Location !== 'undefined' && Location.prototype) {
      var origAssign = Location.prototype.assign;
      if (typeof origAssign === 'function') {
        Location.prototype.assign = function (url) {
          return origAssign.call(this, rewriteSameOriginUrl(String(url)));
        };
      }
      var origLocReplace = Location.prototype.replace;
      if (typeof origLocReplace === 'function') {
        Location.prototype.replace = function (url) {
          return origLocReplace.call(this, rewriteSameOriginUrl(String(url)));
        };
      }
    }
  } catch (_) {}

  // 6c. Intercept dynamic <a> link clicks & <form> submissions targeting root "/"
  document.addEventListener(
    'click',
    function (event) {
      try {
        var el = event.target;
        while (el && el.tagName !== 'A') {
          el = el.parentElement;
        }
        if (!el) return;
        var rawHref = el.getAttribute('href');
        if (!rawHref || rawHref.charAt(0) === '#') return;
        var rewritten = rewriteSameOriginUrl(rawHref);
        if (rewritten !== rawHref) {
          el.setAttribute('href', rewritten);
        }
      } catch (_) {}
    },
    true
  );

  document.addEventListener(
    'submit',
    function (event) {
      try {
        var form = event.target;
        if (!form || form.tagName !== 'FORM') return;
        var rawAction = form.getAttribute('action');
        if (!rawAction) return;
        var rewritten = rewriteSameOriginUrl(rawAction);
        if (rewritten !== rawAction) {
          form.setAttribute('action', rewritten);
        }
      } catch (_) {}
    },
    true
  );
})();
