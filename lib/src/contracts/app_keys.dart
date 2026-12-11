import 'package:flutter/widgets.dart';

abstract final class RbRoutes {
  static const String scheme = 'rb';
  static const String chromeScheme = 'chrome';

  static const String newTab = 'rb://newtab';
  static const String settings = 'rb://settings';
  static const String settingsDownloads = 'rb://settings/downloads';
  static const String settingsAppearance = 'rb://settings/appearance';
  static const String settingsSearch = 'rb://settings/search';
  static const String settingsStartup = 'rb://settings/onStartup';
  static const String settingsPrivacy = 'rb://settings/privacy';
  static const String settingsAbout = 'rb://settings/about';
  static const String extensions = 'rb://extensions';
  static const String downloads = 'rb://downloads';
  static const String history = 'rb://history';
  static const String bookmarks = 'rb://bookmarks';
  static const String apps = 'rb://apps';

  /// The page a new split view's second view shows: the other tabs to
  /// choose from (Chrome's split view new tab page).
  static const String splitViewNewTab = 'rb://split-view-new-tab';
}

abstract final class AppKeys {
  // Root Shells
  static const Key browserShell = Key('rb_browser_shell');
  static const Key pwaShell = Key('rb_pwa_shell');

  // Tab Strip
  static const Key tabStrip = Key('rb_tab_strip');
  static const Key newTabButton = Key('rb_new_tab_button');
  static const Key tabSearchButton = Key('rb_tabsearch_button');
  static const Key tabSearchPopover = Key('rb_tabsearch_popover');
  static Key tabItem(String tabId) => Key('rb_tab_$tabId');
  static Key tabCloseButton(String tabId) => Key('rb_tab_close_$tabId');
  static const Key tabContextMenu = Key('rb_tabmenu');
  static const Key tabMenuSplit = Key('rb_tabmenu_split');
  static const Key tabMenuMute = Key('rb_tabmenu_mute');

  // Split view
  static const Key splitViewButton = Key('rb_split_button');
  static const Key splitMenuSeparate = Key('rb_split_separate');
  static const Key splitViewNewTabPage = Key('rb_split_newtab');
  static const Key splitResizeHandle = Key('rb_split_resize');
  static Key splitViewChoice(String tabId) => Key('rb_split_choice_$tabId');
  static Key splitPane(String tabId) => Key('rb_split_pane_$tabId');
  static Key splitPaneMiniToolbar(String tabId) =>
      Key('rb_split_minibar_$tabId');
  static Key splitPaneClose(String tabId) => Key('rb_split_close_$tabId');

  // Toolbar & Nav
  static const Key browserToolbar = Key('rb_browser_toolbar');
  static const Key backButton = Key('rb_back_button');
  static const Key forwardButton = Key('rb_forward_button');
  static const Key reloadButton = Key('rb_reload_button');
  static const Key homeButton = Key('rb_home_button');

  // Omnibox
  static const Key omniboxField = Key('rb_omnibox_field');
  static const Key siteInfoButton = Key('rb_site_info_button');
  static const Key siteInfoPopover = Key('rb_site_info_popover');
  static const Key bookmarkStarButton = Key('rb_bookmark_star_button');

  // Bookmarks Bar
  static const Key bookmarksBar = Key('rb_bookmarks_bar');
  static Key bookmarkBarItem(String bookmarkId) =>
      Key('rb_bookmark_bar_$bookmarkId');

  // Extensions / Downloads / Profile Toolbar
  static const Key extensionsMenuButton = Key('rb_extensions_menu_button');
  static const Key extensionsMenuPopover = Key('rb_extensions_menu_popover');
  static const Key cwsInstallDialog = Key('rb_cws_install_dialog');
  static const Key cwsInstallConfirm = Key('rb_cws_install_confirm');
  static const Key cwsUninstallDialog = Key('rb_cws_uninstall_dialog');
  static const Key cwsUninstallConfirm = Key('rb_cws_uninstall_confirm');
  static Key pinnedExtensionButton(String extId) => Key('rb_pinned_ext_$extId');
  static const Key downloadsButton = Key('rb_downloads_button');
  static const Key downloadsBubble = Key('rb_downloads_bubble');
  static const Key profileAvatarButton = Key('rb_profile_avatar_button');
  static const Key profilePopover = Key('rb_profile_popover');
  static const Key addProfileButton = Key('rb_add_profile_button');
  static Key profileSwitchItem(String profileId) =>
      Key('rb_profile_switch_$profileId');

  // Browser 3-Dots Menu
  static const Key browserMenuButton = Key('rb_browser_menu_button');
  static const Key browserMenuPopup = Key('rb_browser_menu_popup');
  static const Key menuNewTab = Key('rb_menu_new_tab');
  static const Key menuNewIncognitoTab = Key('rb_menu_new_incognito_tab');
  static const Key menuHistory = Key('rb_menu_history');
  static const Key menuDownloads = Key('rb_menu_downloads');
  static const Key menuBookmarks = Key('rb_menu_bookmarks');
  static const Key menuBookmarksBarToggle = Key('rb_menu_bookmarks_bar_toggle');
  static const Key menuExtensions = Key('rb_menu_extensions');
  static const Key menuManageExtensions = Key('rb_menu_manage_extensions');
  static const Key menuVisitWebStore = Key('rb_menu_visit_web_store');
  static const Key extensionInstalledBubble = Key('rb_extension_installed_bubble');
  static Key extensionContextMenu(String extId) => Key('rb_ext_context_menu_$extId');
  static const Key menuFind = Key('rb_menu_find');
  static const Key menuPrint = Key('rb_menu_print');
  static const Key menuSettings = Key('rb_menu_settings');
  static const Key menuDesktopSiteToggle = Key('rb_menu_desktop_site_toggle');
  static const Key menuCut = Key('rb_menu_cut');
  static const Key menuCopy = Key('rb_menu_copy');
  static const Key menuPaste = Key('rb_menu_paste');

  // Save & Share Submenu
  static const Key saveAndShareMenuItem = Key('rb_menu_save_and_share');
  static const Key saveAndShareSubmenu = Key('rb_save_and_share_submenu');
  static const Key savePageAsMenuItem = Key('rb_menu_save_page_as');
  static const Key savePageMhtOption = Key('rb_save_page_mht');
  static const Key savePageHtmlOption = Key('rb_save_page_html');
  static const Key installPageAsAppMenuItem = Key('rb_menu_install_page_as_app');
  static const Key createShortcutMenuItem = Key('rb_menu_create_shortcut');
  static const Key copyLinkMenuItem = Key('rb_menu_copy_link');
  static const Key sendToDevicesMenuItem = Key('rb_menu_send_to_devices');
  static const Key createQrCodeMenuItem = Key('rb_menu_create_qr_code');

  // QR Modal & Create Shortcut Dialog
  static const Key qrCodeModal = Key('rb_qr_code_modal');
  static const Key qrCodeCopyButton = Key('rb_qr_copy_button');
  static const Key qrCodeDownloadButton = Key('rb_qr_download_button');
  static const Key createShortcutDialog = Key('rb_create_shortcut_dialog');
  static const Key shortcutNameField = Key('rb_shortcut_name_field');
  static const Key shortcutOpenAsWindowCheckbox =
      Key('rb_shortcut_open_as_window_checkbox');
  static const Key shortcutConfirmButton = Key('rb_shortcut_confirm_button');
  static const Key shortcutCancelButton = Key('rb_shortcut_cancel_button');

  // Find Bar
  static const Key findBar = Key('rb_find_bar');
  static const Key findBarField = Key('rb_find_bar_field');
  static const Key findBarPreviousButton = Key('rb_find_prev_button');
  static const Key findBarNextButton = Key('rb_find_next_button');
  static const Key findBarCloseButton = Key('rb_find_close_button');
  static const Key findBarMatchCount = Key('rb_find_match_count');

  // PWA Title Bar, Menu & Extensions
  static const Key pwaTitleBar = Key('rb_pwa_title_bar');
  static const Key pwaExtensionsButton = Key('rb_pwa_extensions_button');
  static const Key pwaExtensionsPopup = Key('rb_pwa_extensions_popup');
  static const Key pwaManageExtensionsButton =
      Key('rb_pwa_manage_extensions_button');
  static const Key pwaMenuButton = Key('rb_pwa_menu_button');
  static const Key pwaMenuPopup = Key('rb_pwa_menu_popup');
  static const Key pwaMenuAppInfo = Key('rb_pwa_menu_app_info');
  static const Key pwaMenuCopyUrl = Key('rb_pwa_menu_copy_url');
  static const Key pwaMenuOpenInBrowser = Key('rb_pwa_menu_open_in_browser');
  static const Key pwaMenuUninstall = Key('rb_pwa_menu_uninstall');
  static const Key pwaMenuPrint = Key('rb_pwa_menu_print');
  static const Key pwaMenuFindAndEdit = Key('rb_pwa_menu_find_and_edit');
  static const Key pwaMenuFind = Key('rb_pwa_menu_find');
  static const Key pwaMenuCut = Key('rb_pwa_menu_cut');
  static const Key pwaMenuCopy = Key('rb_pwa_menu_copy');
  static const Key pwaMenuPaste = Key('rb_pwa_menu_paste');

  // Internal rb:// Pages & rb://settings/* Controls
  static const Key newTabPage = Key('rb_page_newtab');
  static const Key newTabSearchField = Key('rb_newtab_search_field');
  static const Key settingsPage = Key('rb_page_settings');
  static const Key settingsNavDownloads = Key('rb_settings_nav_downloads');
  static const Key settingsNavAppearance = Key('rb_settings_nav_appearance');
  static const Key settingsNavSearch = Key('rb_settings_nav_search');
  static const Key settingsNavStartup = Key('rb_settings_nav_startup');
  static const Key settingsNavPrivacy = Key('rb_settings_nav_privacy');
  static const Key settingsStartupMode = Key('rb_settings_startup_mode');
  static const Key settingsStartupAddPage = Key('rb_settings_startup_add_page');
  static const Key settingsStartupUseCurrent = Key(
    'rb_settings_startup_use_current',
  );
  static const Key settingsNavAbout = Key('rb_settings_nav_about');
  static const Key settingsDownloadsLocationText =
      Key('rb_settings_downloads_location');
  static const Key settingsDownloadsChangeButton =
      Key('rb_settings_downloads_change');
  static const Key settingsAskBeforeDownloadingSwitch =
      Key('rb_settings_ask_before_downloading');
  static const Key settingsShowDownloadsWhenDoneSwitch =
      Key('rb_settings_show_downloads_when_done');
  static const Key settingsThemeModeSelector = Key('rb_settings_theme_mode');
  static const Key settingsBookmarksBarSwitch = Key('rb_settings_bookmarks_bar');
  static const Key settingsDesktopUaSwitch = Key('rb_settings_desktop_ua');
  static const Key settingsSearchEngineSelector =
      Key('rb_settings_search_engine');
  static const Key extensionsPage = Key('rb_page_extensions');
  static const Key downloadsPage = Key('rb_page_downloads');
  static const Key historyPage = Key('rb_page_history');
  static const Key bookmarksPage = Key('rb_page_bookmarks');
  static const Key appsPage = Key('rb_page_apps');
}
