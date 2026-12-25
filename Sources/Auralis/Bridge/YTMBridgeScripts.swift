import Foundation

enum YTMBridgeScripts {
    /// Subtle CSS polish for dark background (eliminates white flash), clean scrollbars, and Audio-Only mode.
    static let styleInjectionScript: String = """
    (function() {
      if (window.__YTMStyleInjected) return;
      window.__YTMStyleInjected = true;

      const css = `
        html, body {
          background-color: #030303 !important;
          overscroll-behavior: none;
        }
        ::-webkit-scrollbar {
          width: 8px;
          height: 8px;
        }
        ::-webkit-scrollbar-track {
          background: transparent;
        }
        ::-webkit-scrollbar-thumb {
          background: rgba(255, 255, 255, 0.18);
          border-radius: 4px;
        }
        ::-webkit-scrollbar-thumb:hover {
          background: rgba(255, 255, 255, 0.34);
        }
        html.ytm-audio-only ytmusic-player video.video-stream {
          opacity: 0 !important;
          visibility: hidden !important;
        }
        html.ytm-audio-only ytmusic-player #song-image,
        html.ytm-audio-only ytmusic-player .song-media-controls {
          opacity: 1 !important;
          display: block !important;
        }
        html.ytm-audio-only ytmusic-av-toggle,
        html.ytm-audio-only .av-toggle.ytmusic-player-page {
          display: none !important;
        }

        /* ===== Native Light Theme for YouTube Music (True-Color Media) ===== */
        html.ytm-light-theme {
          color-scheme: light !important;
          --ytmusic-color-black1: #F2F2F5 !important;
          --ytmusic-color-black2: #EAEAEF !important;
          --ytmusic-color-black3: #E0E0E6 !important;
          --ytmusic-color-black4: #FFFFFF !important;
          --ytmusic-color-blackpure: #F8F8FA !important;
          --ytmusic-color-blackpure-alpha10: rgba(248, 248, 250, 0.1) !important;
          --ytmusic-color-blackpure-alpha60: rgba(248, 248, 250, 0.72) !important;
          --ytmusic-color-white1: #141417 !important;
          --ytmusic-color-white1-alpha10: rgba(0, 0, 0, 0.06) !important;
          --ytmusic-color-white1-alpha15: rgba(0, 0, 0, 0.09) !important;
          --ytmusic-color-white1-alpha20: rgba(0, 0, 0, 0.13) !important;
          --ytmusic-color-white1-alpha25: rgba(0, 0, 0, 0.16) !important;
          --ytmusic-color-white1-alpha30: rgba(0, 0, 0, 0.20) !important;
          --ytmusic-color-white1-alpha50: rgba(0, 0, 0, 0.45) !important;
          --ytmusic-color-white1-alpha70: rgba(0, 0, 0, 0.65) !important;
          --ytmusic-color-white1-alpha95: #141417 !important;
          --ytmusic-color-white-opacity-0-05: rgba(0, 0, 0, 0.04) !important;
          --ytmusic-color-white-opacity-0-5: rgba(0, 0, 0, 0.45) !important;
          --ytmusic-color-grey1: #1C1C1E !important;
          --ytmusic-color-grey2: #52525B !important;
          --ytmusic-color-grey3: #6E6E78 !important;
          --ytmusic-color-grey4: #D4D4DC !important;
          --ytmusic-color-grey5: #E4E4EC !important;
          --ytmusic-text-primary: #141417 !important;
          --ytmusic-text-primary-inverse: #FFFFFF !important;
          --ytmusic-overlay-text-primary: #141417 !important;
          --text-primary-color: #141417 !important;
          --ytmusic-text-secondary: #5A5A64 !important;
          --ytmusic-text-disabled: #9A9AA6 !important;
          --ytmusic-icon-inactive: #52525B !important;
          --ytmusic-icon-active: #141417 !important;
          --ytmusic-nav-bar: #F8F8FA !important;
          --ytmusic-player-bar-background: #FFFFFF !important;
          --ytmusic-general-background-a: #F8F8FA !important;
          --ytmusic-general-background-b: #FFFFFF !important;
          --ytmusic-general-background-c: #F2F2F5 !important;
          --ytmusic-brand-background-solid: #FFFFFF !important;
          --ytmusic-static-brand-white: #141417 !important;
          --ytmusic-setting-item-toggle-active: #D90429 !important;
          --yt-spec-text-primary: #141417 !important;
          --yt-spec-text-secondary: #5A5A64 !important;
          --yt-spec-text-disabled: #9A9AA6 !important;
          --yt-spec-icon-active-other: #141417 !important;
          --yt-spec-icon-inactive: #52525B !important;
          --yt-spec-base-background: #F8F8FA !important;
          --yt-spec-raised-background: #FFFFFF !important;
          --yt-spec-menu-background: #FFFFFF !important;
          --yt-spec-outline: rgba(0, 0, 0, 0.12) !important;
          --yt-spec-10-percent-layer: rgba(0, 0, 0, 0.06) !important;
          --yt-spec-badge-chip-background: rgba(0, 0, 0, 0.07) !important;
          --yt-spec-additive-background: rgba(0, 0, 0, 0.05) !important;
          --yt-spec-inverted-background: #141417 !important;
          --yt-spec-text-primary-inverse: #FFFFFF !important;
          --yt-spec-static-brand-white: #141417 !important;
          --yt-sys-color-baseline--text-primary: #141417 !important;
          --yt-sys-color-baseline--text-primary-inverse: #FFFFFF !important;
          --yt-sys-color-baseline--overlay-text-primary: #141417 !important;
          --yt-sys-color-baseline--overlay-text-secondary: #52525B !important;
          --yt-sys-color-baseline--static-brand-white: #141417 !important;
          --yt-sys-color-baseline--wordmark-text: #141417 !important;
          --yt-sys-color-baseline--inverted-background: #141417 !important;
          --yt-sys-color-baseline--tonal-background: rgba(0, 0, 0, 0.06) !important;
          --yt-sys-color-baseline--additive-background: rgba(0, 0, 0, 0.06) !important;
          --yt-sys-color-baseline--outline: rgba(0, 0, 0, 0.14) !important;
          --yt-sys-color-baseline--outline-rim: rgba(0, 0, 0, 0.12) !important;
          --iron-icon-fill-color: #1C1C1E !important;
          --paper-slider-container-color: rgba(0, 0, 0, 0.14) !important;
        }
        html.ytm-light-theme,
        html.ytm-light-theme body,
        html.ytm-light-theme ytmusic-app,
        html.ytm-light-theme ytmusic-app-layout,
        html.ytm-light-theme ytmusic-browse-response,
        html.ytm-light-theme ytmusic-player-page,
        html.ytm-light-theme #browse-page {
          background-color: #F8F8FA !important;
          color: #141417 !important;
        }
        html.ytm-light-theme #nav-bar-background,
        html.ytm-light-theme ytmusic-nav-bar {
          background-color: #F8F8FA !important;
          border-bottom: 1px solid rgba(0, 0, 0, 0.07) !important;
        }
        html.ytm-light-theme #guide-wrapper,
        html.ytm-light-theme #guide,
        html.ytm-light-theme ytmusic-guide-renderer,
        html.ytm-light-theme #mini-guide-background,
        html.ytm-light-theme #mini-guide {
          background-color: #F2F2F5 !important;
          border-right: 1px solid rgba(0, 0, 0, 0.07) !important;
        }
        html.ytm-light-theme ytmusic-player-bar,
        html.ytm-light-theme #player-bar-background {
          background-color: #FFFFFF !important;
          border-top: 1px solid rgba(0, 0, 0, 0.10) !important;
          box-shadow: 0 -2px 12px rgba(0, 0, 0, 0.05) !important;
          color: #141417 !important;
          --ytmusic-color-white1: #141417 !important;
          --ytmusic-color-white1-alpha95: #141417 !important;
          --ytmusic-text-primary: #141417 !important;
          --ytmusic-text-primary-inverse: #141417 !important;
          --ytmusic-overlay-text-primary: #141417 !important;
          --ytmusic-text-secondary: #52525B !important;
          --ytmusic-static-brand-white: #141417 !important;
          --ytmusic-player-bar-title-color: #141417 !important;
          --ytmusic-ts-title-color: #141417 !important;
          --yt-endpoint-color: #141417 !important;
          --yt-endpoint-visited-color: #141417 !important;
          --yt-endpoint-hover-color: #141417 !important;
          --yt-spec-text-primary: #141417 !important;
          --yt-spec-text-primary-inverse: #141417 !important;
          --yt-spec-text-secondary: #52525B !important;
          --yt-spec-static-brand-white: #141417 !important;
          --yt-spec-static-overlay-text-primary: #141417 !important;
          --yt-sys-color-baseline--text-primary: #141417 !important;
          --yt-sys-color-baseline--text-primary-inverse: #141417 !important;
          --yt-sys-color-baseline--overlay-text-primary: #141417 !important;
          --yt-sys-color-baseline--static-brand-white: #141417 !important;
          --yt-sys-color-baseline--static-white: #141417 !important;
          --yt-spec-icon-active-other: #141417 !important;
          --yt-spec-icon-inactive: #52525B !important;
          --iron-icon-fill-color: #18181B !important;
        }
        html.ytm-light-theme ytmusic-player-bar,
        html.ytm-light-theme ytmusic-player-bar *,
        html.ytm-light-theme ytmusic-player-bar yt-formatted-string,
        html.ytm-light-theme ytmusic-player-bar yt-attributed-string,
        html.ytm-light-theme ytmusic-player-bar .content-info-wrapper,
        html.ytm-light-theme ytmusic-player-bar .content-info-wrapper *,
        html.ytm-light-theme ytmusic-player-bar .title,
        html.ytm-light-theme ytmusic-player-bar .title *,
        html.ytm-light-theme ytmusic-player-bar yt-formatted-string.title,
        html.ytm-light-theme ytmusic-player-bar yt-formatted-string.title *,
        html.ytm-light-theme ytmusic-player-bar yt-attributed-string.title,
        html.ytm-light-theme ytmusic-player-bar yt-attributed-string.title *,
        html.ytm-light-theme ytmusic-player-bar .title a,
        html.ytm-light-theme ytmusic-player-bar .title span,
        html.ytm-light-theme ytmusic-player-bar button,
        html.ytm-light-theme ytmusic-player-bar button span,
        html.ytm-light-theme ytmusic-player-bar tp-yt-paper-icon-button,
        html.ytm-light-theme ytmusic-player-bar .ytSpecButtonShapeNextHost,
        html.ytm-light-theme ytmusic-player-bar .yt-spec-button-shape-next {
          color: #141417 !important;
          -webkit-text-fill-color: #141417 !important;
        }
        html.ytm-light-theme ytmusic-player-bar .content-info-wrapper,
        html.ytm-light-theme ytmusic-player-bar .title,
        html.ytm-light-theme ytmusic-player-bar .title * {
          opacity: 1 !important;
        }
        html.ytm-light-theme ytmusic-player-bar yt-icon,
        html.ytm-light-theme ytmusic-player-bar .yt-icon-shape,
        html.ytm-light-theme ytmusic-player-bar .ytIconWrapperHost,
        html.ytm-light-theme ytmusic-player-bar svg {
          color: #18181B !important;
          fill: #18181B !important;
          filter: none !important;
        }
        html.ytm-light-theme ytmusic-player-bar svg *[fill="none"] {
          fill: none !important;
          stroke: #18181B !important;
        }
        html.ytm-light-theme ytmusic-player-bar svg *[stroke]:not([stroke="none"]) {
          stroke: #18181B !important;
        }
        html.ytm-light-theme ytmusic-player-bar .byline,
        html.ytm-light-theme ytmusic-player-bar .byline *,
        html.ytm-light-theme ytmusic-player-bar .subtitle,
        html.ytm-light-theme ytmusic-player-bar .subtitle *,
        html.ytm-light-theme ytmusic-player-bar .time-info {
          color: #52525B !important;
          -webkit-text-fill-color: #52525B !important;
        }
        html.ytm-light-theme ytmusic-player-bar #progress-bar {
          --paper-slider-container-color: rgba(0, 0, 0, 0.14) !important;
          --paper-slider-secondary-color: rgba(0, 0, 0, 0.22) !important;
          --paper-slider-active-color: #FF0033 !important;
          --paper-slider-knob-color: #FF0033 !important;
        }
        html.ytm-light-theme ytmusic-player-bar #volume-slider {
          --paper-slider-container-color: rgba(0, 0, 0, 0.18) !important;
          --paper-slider-active-color: #18181B !important;
          --paper-slider-knob-color: #18181B !important;
        }

        /* Modern YouTube yt-button-shape & camelCase ytSpecButtonShapeNextHost */
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--text,
        html.ytm-light-theme .ytSpecButtonShapeNextHost {
          color: #18181B !important;
        }
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--text:hover {
          background-color: rgba(0, 0, 0, 0.07) !important;
        }
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal {
          color: #141417 !important;
          background-color: rgba(0, 0, 0, 0.07) !important;
        }
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--tonal:hover {
          background-color: rgba(0, 0, 0, 0.12) !important;
        }
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--outline {
          color: #141417 !important;
          border-color: rgba(0, 0, 0, 0.20) !important;
        }
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--filled {
          color: #FFFFFF !important;
          background-color: #141417 !important;
        }
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--filled yt-icon,
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--filled .yt-icon-shape,
        html.ytm-light-theme .yt-spec-button-shape-next--mono.yt-spec-button-shape-next--filled .ytIconWrapperHost {
          color: #FFFFFF !important;
          fill: #FFFFFF !important;
        }

        /* Global light-surface icons (Nav bar, Sidebar, Lists, Queue) */
        html.ytm-light-theme ytmusic-nav-bar yt-icon,
        html.ytm-light-theme ytmusic-nav-bar .yt-icon-shape,
        html.ytm-light-theme ytmusic-nav-bar .ytIconWrapperHost,
        html.ytm-light-theme ytmusic-nav-bar tp-yt-paper-icon-button,
        html.ytm-light-theme ytmusic-guide-entry-renderer yt-icon,
        html.ytm-light-theme ytmusic-guide-entry-renderer .yt-icon-shape,
        html.ytm-light-theme ytmusic-guide-entry-renderer .title,
        html.ytm-light-theme ytmusic-player-queue-item yt-icon,
        html.ytm-light-theme ytmusic-player-queue-item .yt-icon-shape,
        html.ytm-light-theme ytmusic-responsive-list-item-renderer yt-icon,
        html.ytm-light-theme ytmusic-responsive-list-item-renderer .yt-icon-shape,
        html.ytm-light-theme ytmusic-menu-renderer yt-icon,
        html.ytm-light-theme ytmusic-menu-renderer .yt-icon-shape,
        html.ytm-light-theme ytmusic-menu-renderer .ytIconWrapperHost {
          color: #18181B !important;
          fill: #18181B !important;
          --iron-icon-fill-color: #18181B !important;
        }

        /* Song / Video toggle pill & Player Page tabs */
        html.ytm-light-theme ytmusic-av-toggle,
        html.ytm-light-theme ytmusic-av-toggle .av-toggle,
        html.ytm-light-theme .av-toggle.ytmusic-av-toggle {
          background-color: #E6E6EC !important;
          border: 1px solid rgba(0, 0, 0, 0.08) !important;
          border-radius: 999px !important;
        }
        html.ytm-light-theme ytmusic-av-toggle .song-button,
        html.ytm-light-theme ytmusic-av-toggle .video-button {
          background-color: transparent !important;
          color: #52525B !important;
        }
        html.ytm-light-theme ytmusic-av-toggle .song-button[aria-pressed="true"],
        html.ytm-light-theme ytmusic-av-toggle .video-button[aria-pressed="true"],
        html.ytm-light-theme ytmusic-av-toggle .song-button[aria-selected="true"],
        html.ytm-light-theme ytmusic-av-toggle .video-button[aria-selected="true"],
        html.ytm-light-theme ytmusic-av-toggle [toggle-button-selected],
        html.ytm-light-theme ytmusic-av-toggle[playback-mode="ATV_PREFERRED"] .song-button,
        html.ytm-light-theme ytmusic-av-toggle[playback-mode="OMV_PREFERRED"] .video-button {
          background-color: #FFFFFF !important;
          color: #141417 !important;
          box-shadow: 0 1px 4px rgba(0, 0, 0, 0.14) !important;
        }
        html.ytm-light-theme tp-yt-paper-tab {
          color: #5A5A64 !important;
        }
        html.ytm-light-theme tp-yt-paper-tab.iron-selected {
          color: #141417 !important;
        }
        html.ytm-light-theme #selectionBar.tp-yt-paper-tabs {
          border-color: #141417 !important;
        }
        html.ytm-light-theme .background-gradient.ytmusic-browse-response {
          background-image: linear-gradient(to bottom, rgba(248, 248, 250, 0.72), #F8F8FA 360px) !important;
        }
        html.ytm-light-theme ytmusic-search-box,
        html.ytm-light-theme ytmusic-search-box .search-container {
          background-color: transparent !important;
          border: none !important;
          box-shadow: none !important;
        }
        html.ytm-light-theme ytmusic-search-box .search-box {
          background-color: rgba(0, 0, 0, 0.045) !important;
          border: 1px solid rgba(0, 0, 0, 0.08) !important;
          border-radius: 10px !important;
          box-shadow: none !important;
          transition: background-color 0.15s ease, border-color 0.15s ease !important;
        }
        html.ytm-light-theme ytmusic-search-box[opened] .search-box {
          background-color: #FFFFFF !important;
          border-color: rgba(0, 0, 0, 0.10) !important;
          border-bottom-color: rgba(0, 0, 0, 0.07) !important;
          border-radius: 12px 12px 0 0 !important;
          box-shadow: none !important;
        }
        html.ytm-light-theme ytmusic-search-box[opened] .search-container {
          background-color: #FFFFFF !important;
          border: 1px solid rgba(0, 0, 0, 0.10) !important;
          border-radius: 12px !important;
          box-shadow: 0 12px 32px rgba(0, 0, 0, 0.12) !important;
          overflow: hidden !important;
        }
        html.ytm-light-theme ytmusic-search-box .search-container #suggestion-list,
        html.ytm-light-theme ytmusic-search-box ytmusic-search-suggestions-section,
        html.ytm-light-theme ytmusic-search-suggestions-section #contents {
          background-color: #FFFFFF !important;
          border-top: none !important;
          box-shadow: none !important;
        }
        html.ytm-light-theme ytmusic-search-box input {
          color: #141417 !important;
          background-color: transparent !important;
        }
        html.ytm-light-theme ytmusic-search-box input::placeholder {
          color: #6E6E78 !important;
        }
        html.ytm-light-theme ytmusic-search-box yt-icon,
        html.ytm-light-theme ytmusic-search-box yt-icon-button,
        html.ytm-light-theme ytmusic-search-suggestion yt-icon,
        html.ytm-light-theme ytmusic-search-suggestion yt-icon-button {
          color: #5A5A64 !important;
          fill: #5A5A64 !important;
        }
        html.ytm-light-theme ytmusic-search-suggestion {
          background-color: #FFFFFF !important;
          color: #141417 !important;
        }
        html.ytm-light-theme ytmusic-search-suggestion:hover,
        html.ytm-light-theme ytmusic-search-suggestion[selected],
        html.ytm-light-theme ytmusic-search-suggestion.selected {
          background-color: rgba(0, 0, 0, 0.05) !important;
        }
        html.ytm-light-theme ytmusic-search-suggestion .suggestion,
        html.ytm-light-theme ytmusic-search-suggestion yt-formatted-string {
          color: #141417 !important;
        }
        html.ytm-light-theme ytmusic-nav-bar img.logo,
        html.ytm-light-theme ytmusic-nav-bar .logo {
          filter: invert(1) hue-rotate(180deg) !important;
        }
        html.ytm-light-theme tp-yt-paper-listbox,
        html.ytm-light-theme ytmusic-menu-popup-renderer,
        html.ytm-light-theme ytmusic-multi-page-menu-renderer,
        html.ytm-light-theme tp-yt-paper-dialog {
          background-color: #FFFFFF !important;
          color: #141417 !important;
          box-shadow: 0 8px 28px rgba(0, 0, 0, 0.14) !important;
        }
        html.ytm-light-theme ytmusic-chip-cloud-chip-renderer a {
          background-color: rgba(0, 0, 0, 0.06) !important;
          color: #1C1C1E !important;
        }
        html.ytm-light-theme ytmusic-chip-cloud-chip-renderer[is-selected] a {
          background-color: #141417 !important;
          color: #FFFFFF !important;
        }
        html.ytm-light-theme ytmusic-player-queue-item[selected] {
          background-color: rgba(0, 0, 0, 0.06) !important;
        }
        html.ytm-light-theme .title,
        html.ytm-light-theme yt-formatted-string.title {
          color: #141417 !important;
        }
        html.ytm-light-theme .subtitle,
        html.ytm-light-theme .byline,
        html.ytm-light-theme .time-info {
          color: #5A5A64 !important;
        }
        /* Keep icons placed directly over dark album art / video players crisp white */
        html.ytm-light-theme ytmusic-play-button-renderer,
        html.ytm-light-theme ytmusic-play-button-renderer yt-icon,
        html.ytm-light-theme ytmusic-play-button-renderer .yt-icon-shape,
        html.ytm-light-theme ytmusic-item-thumbnail-overlay-renderer yt-icon,
        html.ytm-light-theme ytmusic-item-thumbnail-overlay-renderer .yt-icon-shape,
        html.ytm-light-theme ytmusic-player .song-media-controls yt-icon,
        html.ytm-light-theme ytmusic-player .song-media-controls .yt-icon-shape,
        html.ytm-light-theme ytmusic-player .song-media-controls .ytIconWrapperHost,
        html.ytm-light-theme ytmusic-player .top-row-buttons yt-icon,
        html.ytm-light-theme ytmusic-player .top-row-buttons .yt-icon-shape,
        html.ytm-light-theme #player .ytp-chrome-controls yt-icon,
        html.ytm-light-theme .play-button {
          color: #FFFFFF !important;
          fill: #FFFFFF !important;
          --ytmusic-play-button-icon-color: #FFFFFF !important;
          --iron-icon-fill-color: #FFFFFF !important;
        }
        html.ytm-light-theme ::-webkit-scrollbar-thumb {
          background: rgba(0, 0, 0, 0.20) !important;
        }
        html.ytm-light-theme ::-webkit-scrollbar-thumb:hover {
          background: rgba(0, 0, 0, 0.36) !important;
        }
      `;

      const inject = () => {
        if (!document.head) return;
        let style = document.getElementById('ytm-desktop-style');
        if (!style) {
          style = document.createElement('style');
          style.id = 'ytm-desktop-style';
          style.textContent = css;
        }
        // Always move to the end of <head> so our light theme wins cascade order
        document.head.appendChild(style);
      };

      if (document.head) {
        inject();
      }
      document.addEventListener('DOMContentLoaded', inject, { once: true });
      window.addEventListener('load', inject, { once: true });
    })();
    """

    /// Playback observer, Speed/Pitch, Audio-Only, Light Theme contrast sync & native control bridge.
    static let bridgeScript: String = """
    (function() {
      if (window.__YTMAppInstalled) return;
      window.__YTMAppInstalled = true;

      function postState(state) {
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ytmBridge) {
            window.webkit.messageHandlers.ytmBridge.postMessage(state);
          }
        } catch (e) {}
      }

      let cachedVideoEl = null;
      function getVideo() {
        if (cachedVideoEl && cachedVideoEl.isConnected) return cachedVideoEl;
        cachedVideoEl = document.querySelector('video.video-stream') || document.querySelector('video');
        return cachedVideoEl;
      }

      let cachedPlayerBarEl = null;
      function getPlayerBar() {
        if (cachedPlayerBarEl && cachedPlayerBarEl.isConnected) return cachedPlayerBarEl;
        cachedPlayerBarEl = document.querySelector('ytmusic-player-bar');
        return cachedPlayerBarEl;
      }

      function getBestArtwork() {
        try {
          const meta = navigator.mediaSession && navigator.mediaSession.metadata;
          if (meta && meta.artwork && meta.artwork.length > 0) {
            let bestSrc = '';
            let bestSize = -1;
            for (let i = 0; i < meta.artwork.length; i++) {
              const item = meta.artwork[i];
              if (!item || !item.src) continue;
              const sz = parseInt(item.sizes || '0', 10) || 0;
              if (sz > bestSize) {
                bestSize = sz;
                bestSrc = item.src;
              }
            }
            if (bestSrc) return bestSrc;
          }
        } catch (e) {}

        const bar = getPlayerBar();
        if (bar) {
          const img = bar.querySelector('img.image') || bar.querySelector('.thumbnail-image-wrapper img');
          if (img && img.src && !img.src.startsWith('data:')) {
            return img.src.replace(/=w\\d+-h\\d+/, '=w544-h544');
          }
        }
        return '';
      }

      function getVideoId(artworkURL) {
        try {
          const player = document.querySelector('ytmusic-player') || document.querySelector('#movie_player');
          if (player && typeof player.playerApi === 'function') {
            const api = player.playerApi();
            if (api && typeof api.getVideoData === 'function') {
              const data = api.getVideoData();
              if (data && data.video_id) return data.video_id;
            }
          }
          const moviePlayer = document.getElementById('movie_player');
          if (moviePlayer && typeof moviePlayer.getVideoData === 'function') {
            const data = moviePlayer.getVideoData();
            if (data && data.video_id) return data.video_id;
          }
        } catch (e) {}

        try {
          const urlParams = new URLSearchParams(window.location.search);
          const v = urlParams.get('v');
          if (v && /^[a-zA-Z0-9_-]{11}$/.test(v)) return v;
        } catch (e) {}

        const bar = getPlayerBar();
        if (bar) {
          const link = bar.querySelector('a[href*="watch?v="]');
          if (link && link.href) {
            const match = link.href.match(/[?&]v=([a-zA-Z0-9_-]{11})/);
            if (match) return match[1];
          }
        }

        if (artworkURL) {
          const match = artworkURL.match(/ytimg\\.com\\/vi(?:_webp)?\\/([a-zA-Z0-9_-]{11})\\//);
          if (match) return match[1];
        }
        return '';
      }

      function getLikeStatus() {
        const bar = getPlayerBar();
        if (!bar) return 'INDIFFERENT';
        const likeRenderer = bar.querySelector('ytmusic-like-button-renderer');
        if (likeRenderer) {
          const attr = likeRenderer.getAttribute('like-status');
          if (attr === 'LIKE' || attr === 'DISLIKE' || attr === 'INDIFFERENT') {
            return attr;
          }
        }
        const likeBtn = bar.querySelector('#button-shape-like button, yt-button-shape.like button, tp-yt-paper-icon-button.like');
        if (likeBtn && likeBtn.getAttribute('aria-pressed') === 'true') {
          return 'LIKE';
        }
        const dislikeBtn = bar.querySelector('#button-shape-dislike button, yt-button-shape.dislike button, tp-yt-paper-icon-button.dislike');
        if (dislikeBtn && dislikeBtn.getAttribute('aria-pressed') === 'true') {
          return 'DISLIKE';
        }
        return 'INDIFFERENT';
      }

      // MARK: - Playback Speed & Audio-Only State
      let desiredPlaybackRate = 1.0;
      let desiredPreservesPitch = true;
      let audioOnlyEnabled = false;
      let switchedAwayFromVideo = false;

      function applyPlaybackRateToVideo() {
        const v = getVideo();
        if (!v) return;
        try {
          if (Math.abs(v.playbackRate - desiredPlaybackRate) > 0.005) {
            v.playbackRate = desiredPlaybackRate;
          }
          if ('preservesPitch' in v) v.preservesPitch = desiredPreservesPitch;
          if ('webkitPreservesPitch' in v) v.webkitPreservesPitch = desiredPreservesPitch;
        } catch (e) {}
      }

      function enforceAudioOnlySwitch() {
        if (!audioOnlyEnabled) return;
        try {
          const toggle = document.querySelector('ytmusic-av-toggle');
          if (toggle && toggle.getAttribute('playback-mode') === 'OMV_PREFERRED') {
            const songBtn = toggle.querySelector('.song-button');
            if (songBtn) {
              switchedAwayFromVideo = true;
              songBtn.click();
            }
          }
        } catch (e) {}
      }

      function restoreVideoModeIfNeeded() {
        if (!switchedAwayFromVideo) return;
        switchedAwayFromVideo = false;
        try {
          const toggle = document.querySelector('ytmusic-av-toggle');
          if (toggle && toggle.getAttribute('playback-mode') !== 'OMV_PREFERRED') {
            const videoBtn = toggle.querySelector('.video-button');
            if (videoBtn) videoBtn.click();
          }
        } catch (e) {}
      }

      let cachedTrackSig = '';
      let cachedArtwork = '';
      let cachedVideoId = '';
      let cachedLikeStatus = 'INDIFFERENT';
      let cachedAudioFormat = '';
      let lastFormatTrackSig = '';
      let lastFormatStartTime = 0;
      let lastObservedAudioItag = '';
      let lastObservedAudioItagTime = 0;
      let pollTickCount = 0;

      const YTM_AUDIO_ITAGS = {
        '774': 'Opus ~256k',
        '141': 'AAC ~256k',
        '251': 'Opus ~160k',
        '140': 'AAC ~128k',
        '250': 'Opus ~70k',
        '249': 'Opus ~50k',
        '139': 'AAC ~48k',
        '600': 'Opus ~35k',
        '599': 'AAC ~32k',
        '256': 'AAC ~192k',
        '258': 'AAC ~384k',
        '325': 'EC-3 ~384k',
        '327': 'AAC ~256k',
        '328': 'EC-3 ~384k'
      };

      // Observe only audio videoplayback entries directly (immune to page clearResourceTimings & buffer noise).
      if (typeof PerformanceObserver === 'function') {
        try {
          const audioObserver = new PerformanceObserver((list) => {
            const entries = list.getEntries();
            for (let i = 0; i < entries.length; i++) {
              const entry = entries[i];
              const name = entry && typeof entry.name === 'string' ? entry.name : '';
              if (!name.includes('videoplayback') || !name.includes('itag=') || name.includes('mime=video')) continue;
              const im = name.match(/[?&]itag=(\\d+)/);
              if (im && YTM_AUDIO_ITAGS[im[1]] && entry.startTime >= lastObservedAudioItagTime) {
                lastObservedAudioItag = YTM_AUDIO_ITAGS[im[1]];
                lastObservedAudioItagTime = entry.startTime;
              }
            }
          });
          audioObserver.observe({ type: 'resource', buffered: true });
        } catch (_) {}
      }

      function readYTMAudioFormatLabel() {
        try {
          // 1. Check live movie_player stats for nerds (most accurate for the active audio track)
          const player = document.getElementById('movie_player');
          if (player && typeof player.getStatsForNerds === 'function') {
            const stats = player.getStatsForNerds();
            if (stats && typeof stats === 'object') {
              const rawFmt = typeof stats.audio_fmt === 'string'
                ? stats.audio_fmt
                : (typeof stats.fmt === 'string' ? stats.fmt : '');
              const m = rawFmt.match(/\\b(\\d{3})\\b/);
              if (m && YTM_AUDIO_ITAGS[m[1]]) return YTM_AUDIO_ITAGS[m[1]];
              const codecs = typeof stats.codecs === 'string' ? stats.codecs.toLowerCase() : '';
              if (codecs.includes('opus')) return 'Opus';
              if (codecs.includes('mp4a')) return 'AAC';
            }
          }
        } catch (_) {}

        // 2. Observed googlevideo audio resource for this track (tight 400ms pre-roll avoids stale previous-track leakage)
        if (lastObservedAudioItag && (lastFormatStartTime === 0 || lastObservedAudioItagTime >= lastFormatStartTime - 400)) {
          return lastObservedAudioItag;
        }

        try {
          // 3. Fallback: player response adaptiveFormats highest active audio format
          const player = document.getElementById('movie_player');
          if (player && typeof player.getPlayerResponse === 'function') {
            const resp = player.getPlayerResponse();
            const fmts = resp && resp.streamingData && resp.streamingData.adaptiveFormats;
            if (Array.isArray(fmts)) {
              let best = null;
              for (const f of fmts) {
                if (!f || typeof f.mimeType !== 'string' || !f.mimeType.startsWith('audio/')) continue;
                if (!best || (f.bitrate || 0) > (best.bitrate || 0)) best = f;
              }
              if (best) {
                const id = String(best.itag || '');
                if (YTM_AUDIO_ITAGS[id]) return YTM_AUDIO_ITAGS[id];
                const kbps = Math.round((best.averageBitrate || best.bitrate || 0) / 1000);
                const codec = best.mimeType.includes('opus') ? 'Opus' : (best.mimeType.includes('mp4a') ? 'AAC' : 'Audio');
                if (kbps > 0) return `${codec} ~${kbps}k`;
              }
            }
          }
        } catch (_) {}

        return '';
      }

      function readMetadata(forceFull) {
        let title = '';
        let artist = '';
        let album = '';

        try {
          const meta = navigator.mediaSession && navigator.mediaSession.metadata;
          if (meta) {
            title = meta.title || '';
            artist = meta.artist || '';
            album = meta.album || '';
          }
        } catch (e) {}

        if (!title || !artist) {
          const bar = getPlayerBar();
          if (bar) {
            if (!title) {
              const titleEl = bar.querySelector('.title.ytmusic-player-bar, yt-formatted-string.title');
              if (titleEl) title = (titleEl.textContent || '').trim();
            }
            if (!artist) {
              const subEl = bar.querySelector('.byline.ytmusic-player-bar, yt-formatted-string.byline');
              if (subEl) {
                const raw = (subEl.textContent || '').trim();
                const parts = raw.split('•').map(s => s.trim()).filter(Boolean);
                if (parts.length > 0) artist = parts[0];
                if (!album && parts.length > 1) album = parts[1];
              }
            }
          }
        }

        const video = getVideo();
        const isPlaying = video ? (!video.paused && !video.ended && video.readyState >= 2) : false;
        const currentTime = video && isFinite(video.currentTime) ? video.currentTime : 0;
        const duration = video && isFinite(video.duration) ? video.duration : 0;
        const volume = video ? Math.round(video.volume * 100) : 100;
        const isMuted = video ? Boolean(video.muted) : false;
        const hasTrack = Boolean(title) || (duration > 0);

        const trackSig = title + '|' + artist + '|' + Math.floor(duration);
        pollTickCount++;
        const needFullDOM = forceFull || trackSig !== cachedTrackSig || !cachedVideoId || (pollTickCount % 4 === 0);
        if (needFullDOM) {
          cachedTrackSig = trackSig;
          cachedArtwork = hasTrack ? getBestArtwork() : '';
          cachedVideoId = hasTrack ? getVideoId(cachedArtwork) : '';
          cachedLikeStatus = getLikeStatus();
          if (trackSig !== lastFormatTrackSig) {
            lastFormatTrackSig = trackSig;
            lastFormatStartTime = (window.performance && typeof performance.now === 'function') ? performance.now() : 0;
            cachedAudioFormat = '';
          }
          if (hasTrack && (!cachedAudioFormat || pollTickCount % 8 === 0)) {
            cachedAudioFormat = readYTMAudioFormatLabel() || cachedAudioFormat;
          }
        }

        return {
          hasTrack,
          videoId: cachedVideoId,
          title,
          artist,
          album,
          artworkURL: cachedArtwork,
          isPlaying,
          currentTime,
          duration,
          volume,
          isMuted,
          likeStatus: cachedLikeStatus,
          audioFormatLabel: hasTrack ? (cachedAudioFormat || 'Stream') : ''
        };
      }

      let lastSentKey = '';
      function emitState(force) {
        const state = readMetadata(Boolean(force));
        // Quarter-second resolution for smooth synced lyrics highlighting
        const quantizedTime = Math.floor(state.currentTime * 4);
        const key = [
          state.hasTrack,
          state.videoId,
          state.title,
          state.artist,
          state.album,
          state.artworkURL,
          state.isPlaying,
          quantizedTime,
          Math.floor(state.duration),
          state.volume,
          state.isMuted,
          state.likeStatus,
          state.audioFormatLabel
        ].join('|');

        if (force || key !== lastSentKey) {
          lastSentKey = key;
          postState(state);
        }
      }

      function clickPlayPauseButton() {
        const bar = getPlayerBar();
        if (!bar) return false;
        const btn =
          bar.querySelector('#play-pause-button') ||
          bar.querySelector('tp-yt-paper-icon-button.play-pause-button');
        if (btn) {
          btn.click();
          return true;
        }
        return false;
      }

      let isLightThemeActive = false;

      function parseRGB(str) {
        if (!str) return null;
        const m = str.match(/rgba?\\(\\s*([\\d.]+)\\s*,\\s*([\\d.]+)\\s*,\\s*([\\d.]+)(?:\\s*,\\s*([\\d.]+))?\\s*\\)/);
        if (m) {
          return { r: Number(m[1]), g: Number(m[2]), b: Number(m[3]), a: m[4] !== undefined ? Number(m[4]) : 1 };
        }
        // WebKit may emit color(srgb r g b / a) on macOS 15+
        const s = str.match(/color\\(\\s*srgb\\s+([\\d.]+)\\s+([\\d.]+)\\s+([\\d.]+)(?:\\s*\\/\\s*([\\d.]+))?\\s*\\)/i);
        if (s) {
          return {
            r: Number(s[1]) * 255,
            g: Number(s[2]) * 255,
            b: Number(s[3]) * 255,
            a: s[4] !== undefined ? Number(s[4]) : 1
          };
        }
        return null;
      }

      function hasDarkBackground(el, stopRoot) {
        let cur = el;
        let depth = 0;
        while (cur && depth < 6) {
          if (cur === stopRoot) break;
          if (cur.nodeType === 1) {
            const bg = parseRGB(getComputedStyle(cur).backgroundColor);
            if (bg && bg.a > 0.5 && bg.r < 90 && bg.g < 90 && bg.b < 90) return true;
          }
          cur = cur.parentElement || (cur.getRootNode && cur.getRootNode().host) || null;
          depth++;
        }
        return false;
      }

      function hasDirectText(el) {
        for (const n of el.childNodes) {
          if (n.nodeType === 3 && n.textContent && n.textContent.trim().length > 0) return true;
        }
        return false;
      }

      function walkLightFix(root, enable) {
        if (!root) return;
        const stack = [root];
        while (stack.length > 0) {
          const el = stack.pop();
          if (!el || el.nodeType !== 1) continue;

          if (!enable) {
            if (el.getAttribute('data-ytm-light-fixed') === '1') {
              el.style.removeProperty('color');
              el.style.removeProperty('-webkit-text-fill-color');
              el.style.removeProperty('opacity');
              el.removeAttribute('data-ytm-light-fixed');
            }
          } else if (hasDirectText(el) && !hasDarkBackground(el, root)) {
            const cs = getComputedStyle(el);
            const c = parseRGB(cs.color);
            const tfRaw = cs.webkitTextFillColor;
            const tf = (tfRaw === cs.color) ? c : parseRGB(tfRaw);
            const isTitleEl = Boolean(el.closest && el.closest('.title'));
            const tooLightColor = c && c.a > 0.05 && c.r > 175 && c.g > 175 && c.b > 175;
            const tooLightFill = tf && tf.a > 0.05 && tf.r > 175 && tf.g > 175 && tf.b > 175;
            const fadedTitle = isTitleEl && Number(cs.opacity) < 0.7;
            if (tooLightColor || tooLightFill || fadedTitle) {
              el.style.setProperty('color', '#141417', 'important');
              el.style.setProperty('-webkit-text-fill-color', '#141417', 'important');
              if (fadedTitle) el.style.setProperty('opacity', '1', 'important');
              el.setAttribute('data-ytm-light-fixed', '1');
            }
          }

          if (el.shadowRoot) {
            for (const child of el.shadowRoot.children) stack.push(child);
          }
          for (const child of el.children) stack.push(child);
        }
      }

      function syncLightThemeBottomBar() {
        try {
          const style = document.getElementById('ytm-desktop-style');
          if (style && document.head && document.head.lastElementChild !== style) {
            document.head.appendChild(style);
          }
          const bar = getPlayerBar();
          if (bar) walkLightFix(bar, isLightThemeActive);
          // Also check any floating player bar rendered outside ytmusic-player-bar
          const appLayout = document.querySelector('ytmusic-app-layout');
          if (appLayout) {
            for (const child of appLayout.children) {
              if (child === bar) continue;
              const rect = child.getBoundingClientRect();
              if (rect.height > 30 && rect.height < 140 && rect.bottom >= window.innerHeight - 24) {
                walkLightFix(child, isLightThemeActive);
              }
            }
          }
        } catch (e) {}
      }

      let smoothFadeEnabled = true;
      let activeFadeTimer = 0;
      let fadeOriginalVolume = null;

      function cancelActiveFade() {
        if (activeFadeTimer) {
          clearInterval(activeFadeTimer);
          activeFadeTimer = 0;
        }
      }

      function rampVideoVolume(video, fromVol, toVol, durationMs, onDone) {
        cancelActiveFade();
        const start = performance.now();
        const dur = Math.max(durationMs, 16);
        activeFadeTimer = setInterval(() => {
          const t = Math.min(1, (performance.now() - start) / dur);
          // Smooth cosine S-curve ease (uses setInterval so fades never stall when WKWebView is hidden)
          const ease = 0.5 - 0.5 * Math.cos(Math.PI * t);
          try { video.volume = Math.max(0, Math.min(1, fromVol + (toVol - fromVol) * ease)); } catch (e) {}
          if (t >= 1) {
            cancelActiveFade();
            if (onDone) onDone();
          }
        }, 16);
      }

      window.__YTMApp = {
        setSmoothFade: function(enabled) {
          smoothFadeEnabled = Boolean(enabled);
        },
        fadeOutAndPause: function(durationMs) {
          const v = getVideo();
          if (!v || v.paused) return;
          const origVol = v.volume;
          const ms = Math.max(120, Number(durationMs) || 4000);
          if (!smoothFadeEnabled || origVol <= 0.01) {
            if (!clickPlayPauseButton()) v.pause();
            setTimeout(() => emitState(true), 120);
            return;
          }
          rampVideoVolume(v, origVol, 0.0, ms, () => {
            if (!clickPlayPauseButton()) v.pause();
            setTimeout(() => {
              try { v.volume = origVol; } catch (e) {}
              emitState(true);
            }, 140);
          });
        },
        playPause: function() {
          const v = getVideo();
          if (v && !v.paused && smoothFadeEnabled && v.volume > 0.02) {
            window.__YTMApp.pause();
            return;
          }
          if (v && v.paused && smoothFadeEnabled && v.volume > 0.02) {
            window.__YTMApp.play();
            return;
          }
          if (!clickPlayPauseButton()) {
            if (v) { v.paused ? v.play() : v.pause(); }
          }
          setTimeout(() => emitState(true), 120);
        },
        play: function() {
          const v = getVideo();
          if (v && v.paused) {
            cancelActiveFade();
            const targetVol = v.volume;
            if (smoothFadeEnabled && targetVol > 0.02) {
              try { v.volume = 0.0; } catch (e) {}
              if (!clickPlayPauseButton()) v.play();
              rampVideoVolume(v, 0.0, targetVol, 160, () => emitState(true));
              return;
            }
            if (!clickPlayPauseButton()) v.play();
          }
          setTimeout(() => emitState(true), 120);
        },
        pause: function() {
          const v = getVideo();
          if (v && !v.paused) {
            const origVol = v.volume;
            fadeOriginalVolume = origVol;
            if (smoothFadeEnabled && origVol > 0.02) {
              rampVideoVolume(v, origVol, 0.0, 140, () => {
                if (!clickPlayPauseButton()) v.pause();
                setTimeout(() => {
                  try { v.volume = origVol; } catch (e) {}
                  fadeOriginalVolume = null;
                  emitState(true);
                }, 90);
              });
              return;
            }
            if (!clickPlayPauseButton()) v.pause();
          }
          setTimeout(() => emitState(true), 120);
        },
        pauseImmediate: function() {
          cancelActiveFade();
          const v = getVideo();
          if (v) {
            if (!v.paused) {
              try { v.pause(); } catch (e) {}
              if (!v.paused) clickPlayPauseButton();
            }
            if (fadeOriginalVolume !== null) {
              try { v.volume = fadeOriginalVolume; } catch (e) {}
              fadeOriginalVolume = null;
            }
          }
          emitState(true);
        },
        next: function() {
          const bar = getPlayerBar();
          const btn = bar && (bar.querySelector('.next-button') || bar.querySelector('tp-yt-paper-icon-button.next-button'));
          if (btn) btn.click();
          setTimeout(() => emitState(true), 250);
        },
        previous: function() {
          const bar = getPlayerBar();
          const btn = bar && (bar.querySelector('.previous-button') || bar.querySelector('tp-yt-paper-icon-button.previous-button'));
          if (btn) btn.click();
          setTimeout(() => emitState(true), 250);
        },
        seekTo: function(seconds) {
          const v = getVideo();
          if (v && isFinite(seconds)) {
            v.currentTime = Math.max(0, Math.min(seconds, v.duration || seconds));
          }
          setTimeout(() => emitState(true), 80);
        },
        setVolume: function(percent) {
          const clamped = Math.max(0, Math.min(100, Number(percent)));
          // Update actual WebKit media element FIRST for instant 0ms audio gain response
          const v = getVideo();
          if (v) {
            v.volume = clamped / 100;
            if (clamped > 0 && v.muted) v.muted = false;
          }
          // Sync YouTube Music's Polymer slider without spamming redundant events
          const bar = getPlayerBar();
          const slider = bar && bar.querySelector('#volume-slider');
          if (slider && Math.abs((Number(slider.value) || 0) - clamped) >= 0.5) {
            slider.value = clamped;
            slider.dispatchEvent(new Event('immediate-value-change', { bubbles: true }));
          }
          clearTimeout(window.__ytmVolSyncTimer);
          window.__ytmVolSyncTimer = setTimeout(() => {
            if (slider) slider.dispatchEvent(new Event('change', { bubbles: true }));
            emitState(true);
          }, 120);
        },
        toggleMute: function() {
          const bar = getPlayerBar();
          const btn = bar && bar.querySelector('.volume.ytmusic-player-bar');
          if (btn) {
            btn.click();
          } else {
            const v = getVideo();
            if (v) v.muted = !v.muted;
          }
          setTimeout(() => emitState(true), 100);
        },
        toggleLike: function() {
          const bar = getPlayerBar();
          if (!bar) return;
          const btn =
            bar.querySelector('#button-shape-like button') ||
            bar.querySelector('yt-button-shape.like button') ||
            bar.querySelector('tp-yt-paper-icon-button.like');
          if (btn) btn.click();
          setTimeout(() => emitState(true), 200);
        },
        toggleDislike: function() {
          const bar = getPlayerBar();
          if (!bar) return;
          const btn =
            bar.querySelector('#button-shape-dislike button') ||
            bar.querySelector('yt-button-shape.dislike button') ||
            bar.querySelector('tp-yt-paper-icon-button.dislike');
          if (btn) btn.click();
          setTimeout(() => emitState(true), 200);
        },
        setPlaybackRate: function(rate, preservesPitch) {
          desiredPlaybackRate = Math.max(0.5, Math.min(2.0, Number(rate) || 1.0));
          desiredPreservesPitch = preservesPitch !== false;
          applyPlaybackRateToVideo();
        },
        setAudioOnly: function(enabled) {
          audioOnlyEnabled = Boolean(enabled);
          if (audioOnlyEnabled) {
            enforceAudioOnlySwitch();
            if (document.documentElement) {
              document.documentElement.classList.add('ytm-audio-only');
            }
          } else {
            if (document.documentElement) {
              document.documentElement.classList.remove('ytm-audio-only');
            }
            restoreVideoModeIfNeeded();
          }
        },
        setLightTheme: function(isLight) {
          isLightThemeActive = Boolean(isLight);
          if (document.documentElement) {
            document.documentElement.classList.toggle('ytm-light-theme', isLightThemeActive);
          }
          const style = document.getElementById('ytm-desktop-style');
          if (style && document.head && document.head.lastElementChild !== style) {
            document.head.appendChild(style);
          }
          syncLightThemeBottomBar();
        },
        forceSync: function() {
          emitState(true);
        }
      };

      let boundVideo = { current: null };
      function bindVideoEvents() {
        const v = getVideo();
        if (v && v !== boundVideo.current) {
          boundVideo.current = v;
          ['play', 'pause', 'ended', 'loadedmetadata', 'durationchange', 'volumechange', 'seeked'].forEach(evt => {
            v.addEventListener(evt, () => {
              if (evt === 'play' || evt === 'loadedmetadata') {
                applyPlaybackRateToVideo();
                enforceAudioOnlySwitch();
                if (isLightThemeActive) scheduleLightBarSync();
              }
              emitState(true);
            }, { passive: true });
          });
          applyPlaybackRateToVideo();
          emitState(true);
        }
      }

      // Coalesced Light Mode bar fixer (never runs synchronously inside MutationObserver!)
      let lightSyncTimer = null;
      let lastLightTitle = '';
      function scheduleLightBarSync() {
        if (!isLightThemeActive || lightSyncTimer) return;
        lightSyncTimer = setTimeout(() => {
          lightSyncTimer = null;
          if (isLightThemeActive) syncLightThemeBottomBar();
        }, 180);
      }

      // Adaptive polling: fast (350ms) when playing, slow (1200ms) when paused to save CPU & battery
      function pollLoop() {
        bindVideoEvents();
        const v = boundVideo.current;
        const playing = Boolean(v && !v.paused && !v.ended);
        if (playing && (Math.abs(desiredPlaybackRate - 1.0) > 0.005 || !desiredPreservesPitch)) {
          applyPlaybackRateToVideo();
        }
        emitState(false);

        if (isLightThemeActive) {
          const curTitle = (navigator.mediaSession && navigator.mediaSession.metadata && navigator.mediaSession.metadata.title) || '';
          if (curTitle !== lastLightTitle) {
            lastLightTitle = curTitle;
            scheduleLightBarSync();
          }
        }
        setTimeout(pollLoop, playing ? 350 : 1200);
      }

      // Coalesced MutationObserver (avoids layout thrashing on scroll/hover)
      let mutationQueued = false;
      const observer = new MutationObserver(() => {
        if (mutationQueued) return;
        mutationQueued = true;
        setTimeout(() => {
          mutationQueued = false;
          bindVideoEvents();
          enforceAudioOnlySwitch();
          if (isLightThemeActive) scheduleLightBarSync();
          emitState(false);
        }, 250);
      });

      const startObserving = () => {
        const target = getPlayerBar() || document.body || document.documentElement;
        if (target) {
          observer.observe(target, { childList: true, subtree: true, attributes: true, attributeFilter: ['like-status', 'src', 'playback-mode'] });
        }
        bindVideoEvents();
        emitState(true);
        pollLoop();
      };

      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', startObserving, { once: true });
      } else {
        startObserving();
      }
    })();
    """
}
