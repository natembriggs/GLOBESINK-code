function GLOBESINK_mean_depth_field(bins_file, mat_file_folder, nbbp_nc, out_mat, float_ixs)
% GLOBESINK_mean_depth_field(bins_file, mat_file_folder, nbbp_nc, out_mat, float_ixs)
%
% Gridded mean depth of the bbp measurements in each cell of a GLOBESINK product, for the
% mean_depth variable of dataset v1.1 (empty in v1.0: depth was never binned).
%
% The per-profile binning is re-run on the per-float files (f<WMO>.mat, f<WMO>_QC.mat) with the
% settings of the published product, to get, for every cast and depth bin, the number of bbp
% samples counted in nfilt and their mean depth (zfilt). These are aggregated to monthly
% per-float bins exactly as GLOBESINK_monthly_perfloat_bins does (shelf and near-bottom
% exclusion, calendar-month time bins), and the counts are checked against the product's own
% monthly bins. Each float-month's mean depth is then gridded as GLOBESINK_monthly_climatology_maps
% grids the data, weighted by the product's sample counts, and the cell counts are checked
% against the product's n_bbp.
%
% As in the published product (v1.0), descending profiles are kept and implausible values are
% not masked.
%
% bins_file        the product's monthly per-float bins (monthly_bins, float_WMOs, t_edges, bin_opts)
% mat_file_folder  folder with f<WMO>.mat and f<WMO>_QC.mat
% nbbp_nc          the product's raw climatology NetCDF (n_bbp, for the identity check)
% out_mat          output .mat (v7): mean_depth (m), sn, and the count-check diagnostics
% float_ixs        optional: indices into float_WMOs to process (for tests; no n_bbp check)
%
% For v1.1 (10 Dec 2026): bins BGC_Argo_monthly_bins_GLOBESINK_global_2025_deep_aligned_beta20260401.mat,
% per-float files in BiogeochemicalArgo/single_float_data_mat_format/, nbbp_nc
% netcdf/GLOBESINK_Zenodo_submission_May2026/GLOBESINK_monthly_climatologies.nc.

B = load(bins_file, 'monthly_bins', 'float_WMOs', 't_edges', 'bin_opts');
mb = B.monthly_bins; wmo = B.float_WMOs(:); t_edges = B.t_edges;
zbin_edges = B.bin_opts.zbin_edges;
nz = numel(zbin_edges) - 1; nt = numel(t_edges) - 1; nf = numel(wmo);
if nargin < 5 || isempty(float_ixs), float_ixs = 1:nf; full_run = true; else, full_run = false; end
nv1 = mb.nfilt.BBP700; nv1(isnan(nv1)) = 0;          % product's per-float monthly counts
nnew = zeros(nz, nt, nf); zsum = zeros(nz, nt, nf);   % rebuilt counts and depth sums

bathmat = load_global_bathymetry();
near_shelf_dist = 10; % km, as run_GLOBESINK_percast_binning
near_shelf_lat_window = round(near_shelf_dist/latlon_dist(bathmat.y(1),0,bathmat.y(2),0));
status = repmat({''}, nf, 1);
t0 = tic;
for k = 1:numel(float_ixs)
    fix = float_ixs(k);
    if mod(k, 50) == 0
        fprintf('float %d/%d, %.1f min\n', k, numel(float_ixs), toc(t0)/60);
    end
    mat_fname = fullfile(mat_file_folder, sprintf('f%d.mat', wmo(fix)));
    QC_fname = fullfile(mat_file_folder, sprintf('f%d_QC.mat', wmo(fix)));
    if ~(exist(mat_fname, 'file') && exist(QC_fname, 'file'))
        status{fix} = 'missing_file'; continue
    end
    S = load(mat_fname, 'biofloat1'); Q = load(QC_fname, 'biofloat_QC1');
    try
        pc = GLOBESINK_per_profile_binning(S.biofloat1, Q.biofloat_QC1, {'BBP700'}, 1, 1, 0, 0, zbin_edges);
    catch err
        status{fix} = ['binning_failed: ' err.message]; continue
    end
    if isempty(pc) || isempty(fieldnames(pc)), status{fix} = 'empty'; continue, end
    fn = fieldnames(pc); p = pc.(fn{1});
    if ~isfield(p, 'nfilt') || ~isfield(p.nfilt, 'BBP700'), status{fix} = 'no_bbp'; continue, end
    % bathymetry near each cast, as run_GLOBESINK_percast_binning
    lats = p.LATITUDE; lons = p.LONGITUDE; bznear = nan(size(lats));
    lonix = interp1(bathmat.x, 1:length(bathmat.x), lons, 'nearest');
    latix = interp1(bathmat.y', 1:length(bathmat.y), lats, 'nearest');
    for ii = reshape(find(~isnan(lats + lons)), 1, [])
        lonw = round(near_shelf_dist/latlon_dist(lats(ii), bathmat.x(1), lats(ii), bathmat.x(2)));
        la = latix(ii) + (-near_shelf_lat_window:near_shelf_lat_window);
        lo = lonix(ii) + (-lonw:lonw);
        la = la(is_between(la, 1, length(bathmat.y))); lo = lo(is_between(lo, 1, length(bathmat.x)));
        bznear(ii) = max(max(bathmat.z(la, lo)));
    end
    % monthly per-float aggregation, as GLOBESINK_monthly_perfloat_bins (exclude_near_shelf = 1)
    gz = bznear < -300;
    if ~any(gz), status{fix} = 'near_shelf_only'; continue, end
    mint = min(p.M_TIME(gz)); maxt = max(p.M_TIME(gz));
    start_tix = find(t_edges < mint, 1, 'last'); end_tix = min(find(t_edges < maxt, 1, 'last'), nt);
    is_near_bottom = zbin_edges(2:end)' * ones(size(p.M_TIME)) > (-ones(nz, 1) * bznear - 200);
    n = p.nfilt.BBP700; n(is_near_bottom) = 0; n(isnan(n)) = 0;
    zf = p.zfilt.BBP700; zf(is_near_bottom) = nan;
    bad = isnan(zf + n) | isinf(zf); zf(bad) = 0; nz_w = n; nz_w(bad) = 0;
    for tix = start_tix:end_tix
        gt = gz & is_between(p.M_TIME, t_edges(tix), t_edges(tix + 1));
        if ~any(gt), continue, end
        nnew(:, tix, fix) = sum(n(:, gt), 2);
        zsum(:, tix, fix) = sum(zf(:, gt) .* nz_w(:, gt), 2);
    end
    status{fix} = 'ok';
end
fprintf('per-float binning done in %.1f min\n', toc(t0)/60);

% check the rebuilt per-float monthly counts against the product's
sel = false(1, 1, nf); sel(float_ixs) = true; sel = repmat(sel, nz, nt, 1);
dn = nnew - nv1; dn(~sel) = 0;
fm_bad = squeeze(any(any(dn ~= 0, 1), 2));
fprintf('float-month-depth bins: %d with data in the product, %d with a different count (%d floats)\n', ...
    nnz(nv1(sel) > 0), nnz(dn), nnz(fm_bad));
zmean = zsum ./ nnew;  % mean depth of each float-month-depth bin
miss = nv1 > 0 & ~(zmean > 0) & sel;
fprintf('%d product bins without a rebuilt depth (%.4f %% of samples)\n', nnz(miss), ...
    100*sum(nv1(miss))/max(sum(nv1(sel)), 1));

% grid as GLOBESINK_deep_offset_field / GLOBESINK_monthly_climatology_maps, weighted by the
% product's counts; float-month bins without a rebuilt depth are left out and counted
lat_edges = -90:4:90; lon_edges = -180:8:180;
[~, mm] = datevec(t_edges(1:end-1)');
sn = zeros(nz, 45, 45, 12); szn = sn; sn_used = sn;
for mix = 1:12
    tm = mm == mix;
    nn0 = nv1(:, tm, :); v = mb.baseline2.BBP700(:, tm, :);
    badc = isnan(v + nn0) | isinf(v); nn0(badc) = 0;
    zz = zmean(:, tm, :); okz = zz > 0; zz(~okz) = 0;
    la = mb.LATITUDE(:, tm, :); lo = mb.LONGITUDE(:, tm, :);
    for latix = 1:45
        glat = la >= lat_edges(latix) & la <= lat_edges(latix + 1);
        if ~any(glat(:)), continue, end
        for lonix = 1:45
            g = glat & lo >= lon_edges(lonix) & lo <= lon_edges(lonix + 1);
            if ~any(g(:)), continue, end
            g2 = reshape(g, 1, []);
            a = reshape(nn0, nz, []); a = a(:, g2);
            w = reshape(okz, nz, []); w = w(:, g2);
            z = reshape(zz, nz, []); z = z(:, g2);
            sn(:, latix, lonix, mix) = sum(a, 2);
            sn_used(:, latix, lonix, mix) = sum(a .* w, 2);
            szn(:, latix, lonix, mix) = sum(a .* w .* z, 2);
        end
    end
end
mean_depth = szn ./ sn_used; mean_depth(sn_used == 0) = NaN;
ncells_diff = NaN;
if full_run
    nb = ncread(nbbp_nc, 'n_bbp'); nb(nb == -9999) = 0;
    ncells_diff = nnz(nb(:) ~= sn(:));
    fprintf('n_bbp reproduced in %d of %d cells\n', numel(nb) - ncells_diff, numel(nb));
    if ncells_diff > 0
        warning('GLOBESINK:meanDepth', 'n_bbp NOT reproduced in %d cells: wrong bins file? (saved for inspection)', ncells_diff);
    end
end
frac_used = sum(sn_used(:))/max(sum(sn(:)), 1);
cells_partial = nnz(sn > 0 & sn_used < sn); cells_none = nnz(sn > 0 & sn_used == 0);
fprintf('samples with a rebuilt depth: %.4f %%; cells partly without: %d; cells with none: %d\n', ...
    100*frac_used, cells_partial, cells_none);
% depth must lie in the cell's depth bin
zl = reshape(zbin_edges(1:end-1), [], 1); zu = reshape(zbin_edges(2:end), [], 1);
outside = ~isnan(mean_depth) & (mean_depth < zl | mean_depth >= zu);
fprintf('cells whose mean depth lies outside their depth bin: %d\n', nnz(outside));
save(out_mat, 'mean_depth', 'sn', 'sn_used', 'nnew', 'nv1', 'status', 'float_ixs', 'zbin_edges', ...
    'ncells_diff', 'frac_used', '-v7.3');
fprintf('wrote %s\n', out_mat);
end
