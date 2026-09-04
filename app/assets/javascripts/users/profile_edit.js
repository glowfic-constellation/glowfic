//= require writable
/* global createTagSelect, setupEditorHelpBox, setupLanguageBar, toggleEditor, setupTinyMCE */

createTagSelect("ContentWarning", "content_warning", "user");

$(document).ready(function() {
  setupWritableEditor();
});

function setupWritableEditor() {
  // Only initialize TinyMCE if it's required
  if ($("#rtf").hasClass('selected')) {
    setupTinyMCE();
  }

  $('#rtf, #html, #md').on('click', function() { toggleEditor(this, 'profile_editor_mode', ['user_profile']); });

  setupEditorHelpBox();
  setupLanguageBar('#user_profile');
}
