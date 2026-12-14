// ═══════════════════════════════════════════════════════════════════════════
// WEBSiGNER - Client Application
// ═══════════════════════════════════════════════════════════════════════════

const state = {
    files: {
        ipa: null,      // first IPA — kept for validation/back-compat
        provision: null,
        p12: null,
        icon: null,
        tweak: null
    },
    ipaFiles: [],       // every IPA queued for this batch
    ipaSource: 'file', // 'file' or 'url'
    ipaUrl: null
};

const MAX_BATCH_IPAS = 20;

// Cloudflare in front of this site refuses any request body over 100 MB with
// its own HTML 413 page, long before the signer's 500 MB limit. 95 MB (decimal)
// leaves room for the certificate, profile and form fields sent alongside.
const MAX_WEB_SIGN_BYTES = 95 * 1000 * 1000;
const WEB_SIGN_SIZE_ADVICE = 'Web signing is limited to 95 MB. Sign it with WebSigner instead (local signing has no size limit).';

// iOS/iPadOS Safari maps `accept` extensions to UTIs it doesn't know for .ipa,
// .mobileprovision and .p12, so the Files picker greys out every file. Dropping
// the attribute on touch Safari makes them selectable; handleFileSelect still
// validates the extension.
function relaxMobileFileAccept() {
    const ua = navigator.userAgent || '';
    const isIOS = /iPad|iPhone|iPod/.test(ua) ||
        (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
    if (!isIOS) return;
    document.querySelectorAll('input[type="file"]').forEach(input => {
        if (input.accept && !input.accept.startsWith('image/')) {
            input.dataset.desktopAccept = input.accept;
            input.removeAttribute('accept');
        }
    });
}

// ═══════════════════════════════════════════════════════════════════════════
// INITIALIZATION
// ═══════════════════════════════════════════════════════════════════════════

document.addEventListener('DOMContentLoaded', () => {
    relaxMobileFileAccept();
    initDropzones();
    initInputs();
    initToggles();
    initCursorEffects();
    updateValidation();
});

// ═══════════════════════════════════════════════════════════════════════════
// IPA SOURCE SELECTION
// ═══════════════════════════════════════════════════════════════════════════

function selectIpaSource(source) {
    state.ipaSource = source;

    // Update toggle buttons
    document.querySelectorAll('.source-btn').forEach(btn => {
        btn.classList.toggle('active', btn.dataset.source === source);
    });

    // Show/hide sections
    document.getElementById('ipa-file-section')?.classList.toggle('hidden', source !== 'file');
    document.getElementById('ipa-url-section')?.classList.toggle('hidden', source !== 'url');

    // Update validation
    updateValidation();
}

function fetchIpaFromUrl() {
    const urlInput = document.getElementById('ipa-url');
    const url = urlInput?.value?.trim();

    if (!url) {
        showError('Please enter a URL');
        return;
    }

    // Basic URL validation
    try {
        new URL(url);
    } catch (e) {
        showError('Please enter a valid URL');
        return;
    }

    // Store the URL
    state.ipaUrl = url;

    // Extract filename from URL
    const filename = url.split('/').pop().split('?')[0] || 'app.ipa';

    // Update UI
    const urlBox = document.querySelector('.url-input-box');
    const selectedEl = document.getElementById('ipa-url-selected');
    const nameEl = document.getElementById('ipa-url-name');
    const displayEl = document.getElementById('ipa-url-display');

    if (urlBox) urlBox.style.display = 'none';
    if (selectedEl) selectedEl.classList.remove('hidden');
    if (nameEl) nameEl.textContent = filename;
    if (displayEl) {
        // Truncate URL for display
        const displayUrl = url.length > 50 ? url.substring(0, 47) + '...' : url;
        displayEl.textContent = displayUrl;
    }

    updateValidation();
}

function clearIpaUrl() {
    state.ipaUrl = null;

    const urlInput = document.getElementById('ipa-url');
    const urlBox = document.querySelector('.url-input-box');
    const selectedEl = document.getElementById('ipa-url-selected');

    if (urlInput) urlInput.value = '';
    if (urlBox) urlBox.style.display = 'flex';
    if (selectedEl) selectedEl.classList.add('hidden');

    updateValidation();
}

// ═══════════════════════════════════════════════════════════════════════════
// DROPZONE HANDLING
// ═══════════════════════════════════════════════════════════════════════════

function initDropzones() {
    const dropzones = document.querySelectorAll('.dropzone');
    const signerTypes = ['ipa', 'provision', 'p12', 'icon', 'tweak'];

    dropzones.forEach(dropzone => {
        const type = dropzone.dataset.type;

        // Only handle signer-specific dropzones, skip others (e.g., checker dropzones)
        if (!signerTypes.includes(type)) return;

        const input = dropzone.querySelector('input[type="file"]');

        // Click to select. The input lives inside the dropzone, so its own
        // click must not bounce back through this handler.
        dropzone.addEventListener('click', (e) => {
            if (e.target === input) return;
            if (e.target.closest('.file-remove, .ipa-file-remove, .btn-add-more')) return;
            input?.click();
        });

        // Drag events — dragenter matters too, some browsers only fire that one
        // when the pointer crosses into a child element of the dropzone.
        ['dragenter', 'dragover'].forEach(evt => {
            dropzone.addEventListener(evt, (e) => {
                e.preventDefault();
                e.stopPropagation();
                if (e.dataTransfer) e.dataTransfer.dropEffect = 'copy';
                dropzone.classList.add('dragover');
            });
        });

        dropzone.addEventListener('dragleave', (e) => {
            e.preventDefault();
            // Ignore the dragleave fired when moving onto a child element
            if (dropzone.contains(e.relatedTarget)) return;
            dropzone.classList.remove('dragover');
        });

        dropzone.addEventListener('drop', (e) => {
            e.preventDefault();
            e.stopPropagation();
            dropzone.classList.remove('dragover');

            const files = e.dataTransfer?.files;
            if (!files || !files.length) return;
            if (type === 'ipa') {
                addIpaFiles(files);
            } else {
                handleFileSelect(type, files[0]);
            }
        });

        // File input change
        input?.addEventListener('change', (e) => {
            const files = e.target.files;
            if (files && files.length) {
                if (type === 'ipa') {
                    addIpaFiles(files);
                } else {
                    handleFileSelect(type, files[0]);
                }
            }
            // Clear so picking the same file twice still fires a change event
            e.target.value = '';
        });
    });

    // A file dropped outside a dropzone otherwise makes the browser navigate
    // to it, losing everything the user has filled in. Text fields keep their
    // own drop behaviour.
    ['dragover', 'drop'].forEach(evt => {
        document.addEventListener(evt, (e) => {
            if (e.target.closest?.('.dropzone, input, textarea')) return;
            if (!e.dataTransfer?.types?.includes('Files')) return;
            e.preventDefault();
        });
    });
}

// ═══════════════════════════════════════════════════════════════════════════
// IPA QUEUE (multi-file)
// ═══════════════════════════════════════════════════════════════════════════

const IPA_EXTENSIONS = ['.ipa', '.tipa'];

function isIpaFile(file) {
    const name = (file.name || '').toLowerCase();
    return IPA_EXTENSIONS.some(ext => name.endsWith(ext));
}

function addIpaFiles(fileList) {
    const incoming = Array.from(fileList);
    const rejected = incoming.filter(f => !isIpaFile(f));
    let accepted = incoming.filter(isIpaFile);

    // Skip files already queued (same name + size)
    accepted = accepted.filter(f => !state.ipaFiles.some(
        q => q.name === f.name && q.size === f.size
    ));

    const room = MAX_BATCH_IPAS - state.ipaFiles.length;
    const overflow = accepted.length - room;
    if (overflow > 0) accepted = accepted.slice(0, Math.max(room, 0));

    state.ipaFiles.push(...accepted);
    state.files.ipa = state.ipaFiles[0] || null;

    if (rejected.length) {
        showError(rejected.length === 1
            ? `"${rejected[0].name}" is not an .ipa or .tipa`
            : `${rejected.length} files skipped — Only .ipa / .tipa accepted`);
    } else if (overflow > 0) {
        showError(`Only ${MAX_BATCH_IPAS} iPAs can be signed at once — ${overflow} skipped`);
    }

    renderIpaList();
    updateValidation();
}

function removeIpaFile(index) {
    state.ipaFiles.splice(index, 1);
    state.files.ipa = state.ipaFiles[0] || null;
    renderIpaList();
    updateValidation();
}

function clearIpaFiles() {
    state.ipaFiles = [];
    state.files.ipa = null;
    const input = document.getElementById('ipa-input');
    if (input) input.value = '';
    renderIpaList();
    updateValidation();
}

function renderIpaList() {
    const list = document.getElementById('ipa-file-list');
    const addMore = document.getElementById('btn-add-more');
    const dropzone = document.getElementById('ipa-dropzone');
    if (!list) return;

    const count = state.ipaFiles.length;

    list.innerHTML = state.ipaFiles.map((file, i) => `
        <div class="ipa-file-item">
            <svg class="ipa-file-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
                <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/>
                <path d="M14 2v6h6"/>
            </svg>
            <div class="ipa-file-info">
                <span class="ipa-file-name">${escapeHtml(file.name)}</span>
                <span class="ipa-file-size">${formatFileSize(file.size)}</span>
            </div>
            <button type="button" class="ipa-file-remove" aria-label="Remove ${escapeHtml(file.name)}" onclick="removeIpaFile(${i})">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 6L6 18M6 6l12 12"/></svg>
            </button>
        </div>`).join('');

    list.classList.toggle('hidden', count === 0);
    addMore?.classList.toggle('hidden', count === 0);
    // Not `has-file`: that rule hides .dropzone-inner, which holds the file
    // input this dropzone still needs for "add more".
    dropzone?.classList.toggle('has-queue', count > 0);

    // Reflect the queue in the dropzone caption so it's obvious files landed
    const primary = dropzone?.querySelector('.dropzone-primary');
    if (primary) {
        primary.textContent = count === 0
            ? 'DROP iPA HERE'
            : `.iPA${count === 1 ? '' : ''} iMPORTED: ${count}`;
    }
}

function handleFileSelect(type, file) {
    // Validate file extension
    const validExtensions = {
        ipa: ['.ipa', '.tipa'],
        provision: ['.mobileprovision'],
        p12: ['.p12', '.pfx'],
        icon: ['.png', '.jpg', '.jpeg', '.webp'],
        tweak: ['.dylib', '.deb']
    };

    const ext = '.' + file.name.split('.').pop().toLowerCase();
    if (!validExtensions[type]?.some(valid => ext === valid || valid.includes(ext))) {
        showError(`Invalid file type for ${type}`);
        return;
    }

    state.files[type] = file;

    // Update UI
    const dropzone = document.getElementById(`${type}-dropzone`);
    const selectedEl = document.getElementById(`${type}-selected`);

    if (dropzone && selectedEl) {
        dropzone.classList.add('has-file');

        const nameEl = selectedEl.querySelector('.file-name');
        const sizeEl = selectedEl.querySelector('.file-size');

        if (nameEl) nameEl.textContent = file.name;
        if (sizeEl) sizeEl.textContent = formatFileSize(file.size);
    }

    // Handle icon preview
    if (type === 'icon') {
        const preview = document.getElementById('icon-preview');
        const img = document.getElementById('icon-image');
        const imgSelected = document.getElementById('icon-image-selected');

        const reader = new FileReader();
        reader.onload = (e) => {
            if (img) img.src = e.target.result;
            if (imgSelected) imgSelected.src = e.target.result;
            if (preview) preview.classList.add('has-image');
        };
        reader.readAsDataURL(file);
    }

    updateValidation();
}

function removeFile(type) {
    state.files[type] = null;

    const dropzone = document.getElementById(`${type}-dropzone`);
    const input = document.getElementById(`${type}-input`);

    if (dropzone) {
        dropzone.classList.remove('has-file', 'uploading');
    }

    if (input) {
        input.value = '';
    }

    // Cancel upload if in progress
    if (type === 'ipa') {
        clearIpaFiles();
    }

    // Handle icon preview reset
    if (type === 'icon') {
        const preview = document.getElementById('icon-preview');
        const img = document.getElementById('icon-image');
        const imgSelected = document.getElementById('icon-image-selected');

        if (preview) preview.classList.remove('has-image');
        if (img) img.src = '';
        if (imgSelected) imgSelected.src = '';
    }

    updateValidation();
}

// ═══════════════════════════════════════════════════════════════════════════
// FORM INPUTS
// ═══════════════════════════════════════════════════════════════════════════

function initInputs() {
    // Icon input is now handled by the dropzone initialization
}

function initToggles() {
    // No longer need toggle label updates since we use checkboxes now
}

function togglePassword() {
    const input = document.getElementById('p12-password');
    const btn = document.querySelector('.toggle-password');

    if (input && btn) {
        const isPassword = input.type === 'password';
        input.type = isPassword ? 'text' : 'password';
        btn.classList.toggle('visible', isPassword);
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// SECTION COLLAPSE
// ═══════════════════════════════════════════════════════════════════════════

function toggleSection(sectionId) {
    const section = document.querySelector(`[data-section="${sectionId}"]`);
    if (section) {
        section.classList.toggle('collapsed');
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// VALIDATION
// ═══════════════════════════════════════════════════════════════════════════

function updateValidation() {
    const missing = [];
    const sections = [];

    // Check IPA based on source mode
    const hasIpa = state.ipaSource === 'file' ? state.files.ipa : state.ipaUrl;
    if (!hasIpa) {
        missing.push('IPA');
        sections.push('ipa');
    }
    if (!state.files.provision) {
        missing.push('Mobile Provision');
        sections.push('assets');
    }
    if (!state.files.p12) {
        missing.push('P12');
        sections.push('assets');
    }

    // Update missing items display
    const missingEl = document.getElementById('missing-items');
    const missingList = document.getElementById('missing-list');
    const signBtn = document.getElementById('sign-btn');

    if (missingEl && missingList) {
        if (missing.length > 0) {
            missingEl.classList.remove('hidden');
            missingList.textContent = missing.join(', ');
        } else {
            missingEl.classList.add('hidden');
        }
    }

    if (signBtn) {
        signBtn.disabled = missing.length > 0;
    }

    // Update section error states
    document.querySelectorAll('.section').forEach(section => {
        const sectionId = section.dataset.section;
        section.classList.toggle('error', sections.includes(sectionId));
    });
}

function highlightMissing() {
    const sections = [];

    const hasIpa = state.ipaSource === 'file' ? state.files.ipa : state.ipaUrl;
    if (!hasIpa) sections.push('ipa');
    if (!state.files.provision || !state.files.p12) sections.push('assets');

    sections.forEach(sectionId => {
        const section = document.querySelector(`[data-section="${sectionId}"]`);
        if (section) {
            section.classList.add('shake');
            section.classList.remove('collapsed');
            setTimeout(() => section.classList.remove('shake'), 500);
        }
    });
}

// ═══════════════════════════════════════════════════════════════════════════
// SIGN ACTION
// ═══════════════════════════════════════════════════════════════════════════

document.getElementById('sign-btn')?.addEventListener('click', () => {
    const hasIpa = state.ipaSource === 'file' ? state.files.ipa : state.ipaUrl;
    if (!hasIpa || !state.files.provision || !state.files.p12) {
        highlightMissing();
        return;
    }

    // Over the cap Cloudflare refuses the upload before the signer sees it,
    // so say so now rather than after a long upload.
    const sizeError = webSignSizeError();
    if (sizeError) {
        showError(sizeError);
        updateStatus('File too large');
        return;
    }

    // Collect all form data
    const formData = new FormData();
    const isBatch = state.ipaSource === 'file';

    // IPA source — the queued files, or a URL the server fetches for us
    if (state.ipaSource === 'url' && state.ipaUrl) {
        formData.append('ipa_url', state.ipaUrl);
    } else {
        state.ipaFiles.forEach(file => formData.append('ipa', file));
    }

    // Required files
    formData.append('provision', state.files.provision);
    formData.append('p12', state.files.p12);

    // Password
    const password = document.getElementById('p12-password')?.value;
    if (password) formData.append('p12_password', password);

    // Advanced options
    const bundleId = document.getElementById('bundle-id')?.value;
    const duplicateInstall = document.getElementById('duplicate-install')?.checked;
    const appName = document.getElementById('app-name')?.value;
    const appVersion = document.getElementById('app-version')?.value;
    const keepWatch = document.getElementById('keep-watch')?.checked;

    const minOsVersion = document.getElementById('min-os-version')?.value;

    if (bundleId) formData.append('bundle_id', bundleId);
    if (duplicateInstall) formData.append('duplicate_install', 'true');
    if (appName) formData.append('app_name', appName);
    if (appVersion) formData.append('app_version', appVersion);
    if (minOsVersion) formData.append('min_os_version', minOsVersion);
    // If keep-watch is NOT checked, we want to remove the watch app
    if (!keepWatch) formData.append('remove_watch', 'true');

    // New advanced options
    const removeUISupportedDevices = document.getElementById('remove-ui-supported-devices')?.checked;
    const enableFileBrowser = document.getElementById('enable-file-browser')?.checked;
    const removeAllExtensions = document.getElementById('remove-all-extensions')?.checked;
    const removeEmbeddedProvision = document.getElementById('remove-embedded-provision')?.checked;
    const enablePromotion = document.getElementById('enable-promotion')?.checked;
    const removeUrlSchemes = document.getElementById('remove-url-schemes')?.checked;
    const enableItunesFileSharing = document.getElementById('enable-itunes-file-sharing')?.checked;
    const enableGameMode = document.getElementById('enable-game-mode')?.checked;
    const addUrlSchemes = document.getElementById('add-url-schemes')?.value;

    if (removeUISupportedDevices) formData.append('remove_ui_supported_devices', 'true');
    if (enableFileBrowser) formData.append('enable_file_browser', 'true');
    if (removeAllExtensions) formData.append('remove_all_extensions', 'true');
    if (removeEmbeddedProvision) formData.append('remove_embedded_provision', 'true');
    if (enablePromotion) formData.append('enable_promotion', 'true');
    if (removeUrlSchemes) formData.append('remove_url_schemes', 'true');
    if (enableItunesFileSharing) formData.append('enable_itunes_file_sharing', 'true');
    if (enableGameMode) formData.append('enable_game_mode', 'true');
    if (addUrlSchemes) formData.append('add_url_schemes', addUrlSchemes);

    // Optional files
    if (state.files.icon) formData.append('icon', state.files.icon);
    if (state.files.tweak) formData.append('tweak', state.files.tweak);

    // Update status
    updateStatus('Signing...');
    setSigningState(true);

    const names = isBatch
        ? state.ipaFiles.map(f => f.name)
        : [document.getElementById('ipa-url-name')?.textContent || 'app.ipa'];
    showBatchPending(names);

    // Multiple IPAs share one cert, so the batch endpoint signs them in one go.
    // A URL source is a single app and still goes through /sign.
    const endpoint = isBatch ? '/api/sign/batch' : '/sign';

    fetch(endpoint, {
        method: 'POST',
        body: formData
    })
    .then(readSignResponse)
    .then(({ ok, data }) => {
        // A missing form field comes back as a list in `detail` (422).
        if (!ok) throw new Error((typeof data.detail === 'string' && data.detail)
            || (typeof data.error === 'string' && data.error)
            || (Array.isArray(data.detail) ? 'Choose an iPA, .p12 file & .mobileprovision file, then try again.'
                                           : 'Signing Failed'));

        // Batch replies with a per-IPA result list; /sign replies with one app
        const results = Array.isArray(data.results)
            ? data.results
            : [{
                filename: names[0],
                success: !!(data.install_url || data.download_url),
                install_url: data.install_url || data.download_url,
                error: data.error || data.detail,
            }];

        renderBatchResults(results);
        const signed = results.filter(r => r.success).length;
        updateStatus(signed ? `Signed ${signed}/${results.length}` : 'Signing Failed');

        // Do NOT auto-navigate to itms-services:// — from an http:// IP page Safari
        // shows "Open this page in iTunes?" instead of the OTA install sheet.
        // User taps ↓ Install (gesture) to get "host would like to install…".
    })
    .catch(error => {
        console.error('Sign Error:', error);
        renderBatchResults(names.map(n => ({
            filename: n, success: false, error: error.message || 'Signing Failed',
        })));
        updateStatus('Error Signing');
        showError(error.message || 'Signing Failed');
    })
    .finally(() => setSigningState(false));
});

// The whole batch goes up as one request, so the cap applies to the total too.
function webSignSizeError() {
    if (state.ipaSource !== 'file') return null;
    const tooBig = state.ipaFiles.find(f => f.size > MAX_WEB_SIGN_BYTES);
    if (tooBig) return `"${tooBig.name}" is too large to sign on the web. ${WEB_SIGN_SIZE_ADVICE}`;

    const parts = [...state.ipaFiles, state.files.provision, state.files.p12, state.files.icon, state.files.tweak];
    const total = parts.reduce((sum, f) => sum + (f ? f.size : 0), 0);
    if (total > MAX_WEB_SIGN_BYTES) {
        return 'Files are over 95 MB, the limit for one web signing upload. ' +
            'Sign fewer apps at once, or sign them with SignSt0re instead (local signing has no size limit).';
    }
    return null;
}

// Cloudflare answers some failures itself with an HTML page (413 for a body
// over 100 MB, 5xx when the signer is slow), so never assume JSON.
function readSignResponse(response) {
    if (response.status === 413) {
        throw new Error(`Oops, file is too large for web signing. ${WEB_SIGN_SIZE_ADVICE}`);
    }
    return response.json()
        .catch(() => {
            throw new Error(`The signing server sent a fucking unexpected response (HTTP ${response.status}). Please try again.`);
        })
        .then(data => ({ ok: response.ok, data }));
}

// ═══════════════════════════════════════════════════════════════════════════
// BATCH RESULTS
// ═══════════════════════════════════════════════════════════════════════════

function setSigningState(signing) {
    const btn = document.getElementById('sign-btn');
    if (!btn) return;
    btn.disabled = signing;
    btn.classList.toggle('signing', signing);
    const label = btn.querySelector('.btn-text');
    if (label) label.textContent = signing ? 'SiGNiNG…' : 'SiGN APPLiCATiON';
}

function batchResultItem(r) {
    const cls = r.pending ? 'signing' : (r.success ? '' : 'failed');
    const icon = r.pending
        ? '<circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/>'
        : (r.success ? '<path d="M20 6L9 17l-5-5"/>'
                     : '<circle cx="12" cy="12" r="10"/><line x1="15" y1="9" x2="9" y2="15"/><line x1="9" y1="9" x2="15" y2="15"/>');
    const detail = r.pending
        ? '<span class="result-status">Signing…</span>'
        : (r.success ? '' : `<span class="result-error">${escapeHtml(r.error || 'Signing failed')}</span>`);
    const link = (!r.pending && r.success && r.install_url)
        ? `<a class="result-link" href="${escapeHtml(r.install_url)}">
               <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 5v14M5 12l7 7 7-7"/></svg>
               Install
           </a>`
        : '';
    return `
        <div class="batch-result-item ${cls}">
            <svg class="result-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">${icon}</svg>
            <div class="result-info">
                <span class="result-name">${escapeHtml(r.app_name || r.filename || 'App')}</span>
                ${detail}
            </div>
            ${link}
        </div>`;
}

function paintBatch(items, counterText) {
    const panel = document.getElementById('batch-results');
    const list = document.getElementById('batch-results-list');
    const counter = document.getElementById('batch-results-counter');
    if (!panel || !list) return;
    list.innerHTML = items.map(batchResultItem).join('');
    if (counter) counter.textContent = counterText;
    panel.classList.remove('hidden');
    panel.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
}

function showBatchPending(names) {
    paintBatch(names.map(n => ({ filename: n, pending: true })), '');
}

function renderBatchResults(results) {
    const signed = results.filter(r => r.success).length;
    paintBatch(results, `${signed}/${results.length} signed`);
}

function resetBatchResults() {
    document.getElementById('batch-results')?.classList.add('hidden');
    const list = document.getElementById('batch-results-list');
    if (list) list.innerHTML = '';
    clearIpaFiles();
    updateStatus('Ready');
    window.scrollTo({ top: 0, behavior: 'smooth' });
}

// ═══════════════════════════════════════════════════════════════════════════
// UTILITIES
// ═══════════════════════════════════════════════════════════════════════════

function formatFileSize(bytes) {
    if (bytes === 0) return '0 Bytes';

    const k = 1024;
    const sizes = ['Bytes', 'KB', 'MB', 'GB'];
    const i = Math.floor(Math.log(bytes) / Math.log(k));

    return parseFloat((bytes / Math.pow(k, i)).toFixed(2)) + ' ' + sizes[i];
}

function updateStatus(text) {
    const statusText = document.querySelector('.status-text');
    if (statusText) {
        statusText.textContent = text.toUpperCase();
    }
}

function escapeHtml(str) {
    const d = document.createElement('div');
    d.textContent = str == null ? '' : String(str);
    return d.innerHTML;
}

let toastTimer = null;

function showError(message) {
    console.error(message);

    let toast = document.getElementById('fs-toast');
    if (!toast) {
        toast = document.createElement('div');
        toast.id = 'fs-toast';
        toast.setAttribute('role', 'alert');
        toast.style.cssText = [
            'position:fixed', 'left:50%', 'bottom:24px', 'transform:translateX(-50%)',
            'max-width:min(520px,calc(100vw - 32px))', 'z-index:9999',
            'padding:0.75rem 1rem', 'border-radius:10px',
            'background:rgba(30,10,18,0.96)', 'border:1px solid rgba(255,100,100,0.4)',
            'color:#f7a71b', "font-family:'JetBrains Mono',monospace", 'font-size:0.8rem',
            'line-height:1.4', 'box-shadow:0 8px 32px rgba(0,0,0,0.5)',
            'opacity:0', 'transition:opacity 0.2s ease', 'pointer-events:none',
        ].join(';');
        document.body.appendChild(toast);
    }

    toast.textContent = message;
    requestAnimationFrame(() => { toast.style.opacity = '1'; });

    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { toast.style.opacity = '0'; }, 5000);
}

// ═══════════════════════════════════════════════════════════════════════════
// CURSOR EFFECTS
// ═══════════════════════════════════════════════════════════════════════════

function initCursorEffects() {
    const cursorGlow = document.querySelector('.cursor-glow');
    const cursorGlowSecondary = document.querySelector('.cursor-glow-secondary');
    const gridHighlight = document.querySelector('.grid-highlight');

    if (!cursorGlow || !gridHighlight) return;

    const glowLayers = [cursorGlow, cursorGlowSecondary, gridHighlight].filter(Boolean);
    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');

    let mouseX = 0;
    let mouseY = 0;
    let currentX = 0;
    let currentY = 0;
    let isActive = false;
    let rafId = null;

    // Smooth lerp function
    const lerp = (start, end, factor) => start + (end - start) * factor;

    // transform is compositor-only: moving the small glow layers never
    // triggers style recalc or repaint, unlike the old full-viewport
    // gradient repositioning via --mouse-x/--mouse-y custom properties
    function applyPosition() {
        const transform = `translate3d(${currentX}px, ${currentY}px, 0)`;
        for (const layer of glowLayers) {
            layer.style.transform = transform;
        }
    }

    // Animation loop: only runs while the glow is still catching up to the
    // cursor, then cancels itself instead of ticking at refresh rate forever
    function animate() {
        currentX = lerp(currentX, mouseX, 0.08);
        currentY = lerp(currentY, mouseY, 0.08);

        if (Math.abs(mouseX - currentX) < 0.5 && Math.abs(mouseY - currentY) < 0.5) {
            currentX = mouseX;
            currentY = mouseY;
            applyPosition();
            rafId = null;
            return;
        }

        applyPosition();
        rafId = requestAnimationFrame(animate);
    }

    function startLoop() {
        if (rafId === null && !document.hidden) {
            rafId = requestAnimationFrame(animate);
        }
    }

    function stopLoop() {
        if (rafId !== null) {
            cancelAnimationFrame(rafId);
            rafId = null;
        }
    }

    function setTarget(x, y) {
        if (reducedMotion.matches) return;

        mouseX = x;
        mouseY = y;

        if (!isActive) {
            isActive = true;
            // Snap into place on (re)activation instead of sweeping across the page
            currentX = mouseX;
            currentY = mouseY;
            applyPosition();
            for (const layer of glowLayers) {
                layer.classList.add('active');
            }
        }

        startLoop();
    }

    function deactivate() {
        isActive = false;
        stopLoop();
        for (const layer of glowLayers) {
            layer.classList.remove('active');
        }
    }

    // Mouse move handler
    function handleMouseMove(e) {
        setTarget(e.clientX, e.clientY);
    }

    // Mouse leave handler - fade out when leaving window
    function handleMouseLeave(e) {
        // Check if actually leaving the window
        if (e.relatedTarget === null || e.relatedTarget.nodeName === 'HTML') {
            deactivate();
        }
    }

    // Also handle when mouse goes out of bounds
    function handleMouseOut(e) {
        // If leaving to outside the document
        if (!e.relatedTarget && !e.toElement) {
            deactivate();
        }
    }

    // Touch handlers for mobile
    function handleTouchStart(e) {
        const touch = e.touches[0];
        setTarget(touch.clientX, touch.clientY);

        // Create ripple effect on tap
        createRipple(touch.clientX, touch.clientY);
    }

    function handleTouchMove(e) {
        const touch = e.touches[0];
        setTarget(touch.clientX, touch.clientY);
    }

    function handleTouchEnd() {
        // Keep the glow visible for a moment after touch ends
        setTimeout(() => {
            if (!isActive) return;
            deactivate();
        }, 500);
    }

    // Create ripple effect
    function createRipple(x, y) {
        if (reducedMotion.matches) return;

        const ripple = document.createElement('div');
        ripple.className = 'tap-ripple';

        const size = 200;
        ripple.style.width = `${size}px`;
        ripple.style.height = `${size}px`;
        ripple.style.left = `${x - size / 2}px`;
        ripple.style.top = `${y - size / 2}px`;

        document.body.appendChild(ripple);

        // Remove ripple after animation
        ripple.addEventListener('animationend', () => {
            ripple.remove();
        });
    }

    // Click ripple for desktop
    function handleClick(e) {
        // Only create ripple if clicking on background areas
        if (e.target === document.body ||
            e.target.classList.contains('grid-bg') ||
            e.target.classList.contains('container')) {
            createRipple(e.clientX, e.clientY);
        }
    }

    // Attach event listeners
    document.addEventListener('mousemove', handleMouseMove);
    document.documentElement.addEventListener('mouseleave', handleMouseLeave);
    document.addEventListener('mouseout', handleMouseOut);
    document.addEventListener('touchstart', handleTouchStart, { passive: true });
    document.addEventListener('touchmove', handleTouchMove, { passive: true });
    document.addEventListener('touchend', handleTouchEnd);
    document.addEventListener('click', handleClick);

    // Also fade out if window loses focus
    window.addEventListener('blur', deactivate);

    // Pause while the tab is hidden, resume catching up when it returns
    document.addEventListener('visibilitychange', () => {
        if (document.hidden) {
            stopLoop();
        } else if (isActive) {
            startLoop();
        }
    });

    // Initialize position to center
    mouseX = window.innerWidth / 2;
    mouseY = window.innerHeight / 2;
    currentX = mouseX;
    currentY = mouseY;
    applyPosition();
}
