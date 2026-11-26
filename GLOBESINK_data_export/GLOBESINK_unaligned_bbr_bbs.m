function GLOBESINK_unaligned_bbr_bbs(bins_file, offsets_xlsx, ref_nc, out_mat)
% GLOBESINK_unaligned_bbr_bbs(bins_file, offsets_xlsx, ref_nc, out_mat)
%
% Refractory (bbr) and labile (bbs) small-particle backscattering of a GLOBESINK
% product recomputed WITHOUT the deep-alignment offsets, added to dataset v1.1
% so that users can see what the alignment did to these two variables.
%
% The deep alignment adds one constant per float to every absolute bbp type
% (apply_GLOBESINK_deep_offsets), so the unaligned baseline of each float is
% the aligned baseline minus that float's offset. From there this function
% repeats exactly what GLOBESINK_monthly_climatology_maps does for bbr and bbs:
%   1. grid baseline2.BBP700 into monthly maps (measurement-weighted means);
%   2. bbr = per-cell minimum, over depths and months, of the smoothed and
%      interpolated baseline2 (GLOBESINK_spatial_interpolation, min_n = 1);
%   3. bbs = max(baseline2 - bbr, 0), NaN where baseline2 is NaN.
% The same steps are run on the aligned bins first, and must reproduce the
% product's bbr and bbs (ref_nc) to single precision, so the only difference
% between the two versions is the offsets.
%
% bins_file     deep-aligned monthly per-float bins (monthly_bins, float_WMOs, t_edges)
% offsets_xlsx  the applied per-float offset table (WMO, offset; NaN = not aligned)
% ref_nc        the product's raw climatology (bbr, bbs, n_bbp used as checks)
% out_mat       output .mat (v7) with bbr_unaligned and bbs_unaligned, in the
%               product's (depth x lat x lon x month) layout before export
%
% For dataset v1.1 (26 Nov 2026): bins
% BGC_Argo_monthly_bins_GLOBESINK_global_2025_deep_aligned_beta20260401.mat, offsets
% netcdf/GLOBESINK_Zenodo_corrections_Oct2026/GLOBESINK_BBP700_deep_offsets.xlsx,
% ref_nc the published v1.0 GLOBESINK_monthly_climatologies.nc.

B = load(bins_file, 'monthly_bins', 'float_WMOs', 't_edges');
mb = B.monthly_bins; wmo = B.float_WMOs;
T = readtable(offsets_xlsx);
[tf, loc] = ismember(wmo, T{:,1});
offf = zeros(numel(wmo), 1); offf(tf) = T{loc(tf), 2};
offf(isnan(offf)) = 0; % floats with no neighbour in range were not aligned
fprintf('%d of %d floats carry a non-zero offset\n', nnz(offf ~= 0), numel(wmo));

lat_interval = 4; lon_interval = 8;
v_al = mb.baseline2.BBP700;
v_un = v_al - repmat(reshape(offf, 1, 1, []), size(v_al, 1), size(v_al, 2), 1);
n = mb.nfilt.BBP700;

[bbr_al, bbs_al, nmap, lat_edges, lon_edges] = bbr_bbs(v_al, n, mb, B.t_edges, lat_interval, lon_interval);
[bbr_un, bbs_un] = bbr_bbs(v_un, n, mb, B.t_edges, lat_interval, lon_interval);

% --- checks against the product -------------------------------------------
% The NetCDF stores (month, lon, lat, depth) in C order; ncread returns it
% reversed, i.e. depth x lat x lon x month, the layout used here.
nb = ncread(ref_nc, 'n_bbp'); nb(nb == -9999) = 0;
assert(isequal(size(nb), size(nmap)), 'GLOBESINK:unaligned', 'layout mismatch');
if any(nb(:) ~= nmap(:))
    error('GLOBESINK:unaligned', 'n_bbp not reproduced in %d cells: wrong bins file?', nnz(nb(:) ~= nmap(:)));
end
check(ncread(ref_nc, 'bbr'), bbr_al, 'bbr');
check(ncread(ref_nc, 'bbs'), bbs_al, 'bbs');

bbr_unaligned = single(bbr_un); bbs_unaligned = single(bbs_un); %#ok<NASGU>
save(out_mat, 'bbr_unaligned', 'bbs_unaligned', 'lat_edges', 'lon_edges', '-v7');
fprintf('aligned rerun reproduces bbr and bbs; wrote %s\n', out_mat);
end

function [bbr4, bbs, nmap, lat_edges, lon_edges] = bbr_bbs(v, n, mb, t_edges, lat_interval, lon_interval)
% Gridding of baseline2.BBP700 exactly as GLOBESINK_monthly_climatology_maps.
lat_edges = -90:lat_interval:90; lon_edges = -180:lon_interval:180;
mmap = numel(lat_edges) - 1; nlon = numel(lon_edges) - 1; nz = size(v, 1);
[~, mm] = datevec(t_edges(1:end-1)');
maps.baseline2.BBP700 = nan(nz, mmap, nlon, 12);
maps.nfilt.BBP700 = zeros(nz, mmap, nlon, 12);
for mix = 1:12
    tm = mm == mix;
    v2 = reshape(v(:, tm, :), nz, []); n2 = reshape(n(:, tm, :), nz, []);
    la = mb.LATITUDE(:, tm, :); lo = mb.LONGITUDE(:, tm, :);
    for latix = 1:mmap
        glat = is_between(la, lat_edges(latix + [0 1]));
        if ~any(glat(:)), continue, end
        for lonix = 1:nlon
            g = glat & is_between(lo, lon_edges(lonix + [0 1]));
            if ~any(g(:)), continue, end
            g2 = reshape(g, 1, []);
            vp = v2(:, g2); np = n2(:, g2);
            bad = isnan(vp + np) | isinf(vp); vp(bad) = 0; np(bad) = 0;
            maps.baseline2.BBP700(:, latix, lonix, mix) = sum(vp .* np, 2) ./ sum(np, 2);
            % nfilt as the product grids it (its own NaN mask, not baseline2's)
            nraw = n2(:, g2); nraw(isnan(nraw)) = 0;
            maps.nfilt.BBP700(:, latix, lonix, mix) = sum(nraw, 2);
        end
    end
end
maps.total.PRES = maps.baseline2.BBP700; % only its size is used
nmap = maps.nfilt.BBP700;
mi = GLOBESINK_spatial_interpolation(maps, 1, lat_interval, lon_interval, lat_edges, lon_edges, {'baseline2'}, {'BBP700'});
bbr = min(min(mi.baseline2.BBP700, [], 1), [], 4);
bbr4 = repmat(bbr, nz, 1, 1, 12);
bbs = max(maps.baseline2.BBP700 - bbr4, 0);
bbs(isnan(maps.baseline2.BBP700)) = NaN;
end

function check(ref, new, name)
ref(ref == -9999) = NaN;
both = ~isnan(ref) & ~isnan(new);
onlyone = xor(isnan(ref), isnan(new));
rel = abs(double(new(both)) - double(ref(both))) ./ max(abs(double(ref(both))), 1e-12);
fprintf('%s: %d cells, %d NaN mismatches, max relative difference %.2e\n', name, nnz(both), nnz(onlyone), max([rel; 0]));
if nnz(onlyone) > 0 || max([rel; 0]) > 1e-5
    error('GLOBESINK:unaligned', '%s not reproduced by the aligned rerun', name);
end
end
