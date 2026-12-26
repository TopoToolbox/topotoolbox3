function [DEMr,T] = rotate(DEM,options)

%ROTATE Rotate a GRIDobj into a local coordinate system
%
% Syntax
%
%     [DEMr,T] = rotate(DEM)
%     [DEMr,T] = rotate(DEM,'theta',angle)
%     DEMr     = rotate(DEM,'transform',T)
%
% Description
%
%     rotate rotates a GRIDobj counterclockwise and resamples it onto a
%     new, regular grid with the same cell size. By default, the rotation
%     angle is derived from a principal component analysis (PCA) of the
%     coordinates of all valid (non-NaN) cells, so that the longest axis
%     of the DEM is aligned with the x-axis. Alternatively, the angle can
%     be set manually. No scaling is applied, so that units are preserved.
%
%     The output grid is placed in a local coordinate system: its lower
%     left corner (outer edge of the lower left cell) is at x = 0, y = 0.
%     The extent of the output grid is determined by the rotated valid
%     cells only. Cells of the output grid that are not covered by the
%     input DEM are set to NaN.
%
% Input arguments
%
%     DEM     digital elevation model (class: GRIDobj)
%
%     Parameter name/value pairs
%
%     'transform'   structure T returned by a previous call. The same
%                   rotation, pivot and output grid geometry are applied,
%                   so that several grids can be transformed identically.
%                   Cannot be combined with 'theta'.
%     'theta'       rotation angle in degrees (counterclockwise). If
%                   neither 'theta' nor 'transform' is given, the angle is
%                   calculated by PCA.
%     'o'           1x2 vector [x y], pivot for a user-defined 'theta'.
%                   Default is the center of the DEM.
%     'mask'        GRIDobj (logical) of cells used for the PCA and the
%                   output extent.
%     'cliptomask'  if true (default), the output extent is based on valid
%                   (or masked) cells only.
%
% Output arguments
%
%     DEMr    rotated GRIDobj
%     T       structure with the transformation:
%             T.theta   angle in degrees (counterclockwise)
%             T.origin  pivot [x y] in input coordinates
%             T.shift   [x y] shift to the lower left corner
%             T.R       2x2 rotation matrix
%             T.xlim, T.ylim  extent of the output grid
%             Transform points with  pn = (p-T.origin)*T.R.' - T.shift
%
% Example
%
%      DEM  = GRIDobj('srtm_bigtujunga30m_utm11.tif');
%      G    = arcslope(DEM);
%      FD   = FLOWobj(DEM);
%      S    = STREAMobj(FD,'minarea',10000);
%      S    = klargestconncomps(S);
%      D    = drainagebasins(FD,S);
%      DEM  = clip(DEM,D>0);
%      DEMr = rotate(DEM);
%      figure
%      subplot(1,2,1); imageschs(DEM)
%      subplot(1,2,2); imageschs(DEMr)
%     
%      [DEMr,T] = rotate(DEM);
%      Gr   = rotate(G,'transform',T);
%      figure
%      subplot(1,2,1);
%      imageschs(DEMr,Gr,'clim',[0 1])
%      % if you want to clip the output
%      subplot(1,2,2);
%      Gr   = clip(Gr,~isnan(DEMr));
%      imageschs(DEMr,Gr,'clim',[0 1])
%
% Notes
%
%     - The output is resampled by interpolation. Linear interpolation
%       slightly smooths the data.
%     - The output has no coordinate reference system.
%     - Requires the Image Processing Toolbox (imwarp, rigidtform2d;
%       R2022b or later), the Mapping Toolbox (maprefcells) and, for the
%       PCA option, the Statistics and Machine Learning Toolbox (pca).
%     - The orientation of the PCA axis is ambiguous. The first principal
%       component is oriented towards positive x, so the angle lies
%       between -90 and 90 degrees.
%
% See also: GRIDobj/crop, imwarp, pca
%
% Author: Wolfgang Schwanghart (schwangh[at]uni-potsdam.de)
% Date: 12. December, 2026

arguments
    DEM GRIDobj
    options.transform = []
    options.theta (1,1) double = NaN
    options.o (1,2) double = NaN
    options.method = 'linear'
    options.mask = []
    options.cliptomask (1,1) = true
end

if ~isempty(options.transform) && ~isnan(options.theta)
    error('Use either ''transform'' or ''theta'', not both.')
end

cs = DEM.cellsize;

% source extent: always the FULL grid (outer cell edges), because it must
% match the size of DEM.Z in the imref2d object below
if ~isempty(DEM.georef)
    Rsource = DEM.georef;
    xlim0   = Rsource.XWorldLimits;
    ylim0   = Rsource.YWorldLimits;
else
    [x,y]   = getcoordinates(DEM);
    xlim0   = [min(x) max(x)] + [-.5 .5]*cs;
    ylim0   = [min(y) max(y)] + [-.5 .5]*cs;
end

if ~isempty(options.transform)
    % ---- reuse a transformation from a previous call ----
    T = options.transform;
    req = {'theta','origin','shift','xlim','ylim'};
    if ~isstruct(T) || ~all(isfield(T,req))
        error('''transform'' must be a structure returned by rotate.')
    end
    theta = T.theta;
    o     = T.origin;
    shift = T.shift;
    xl    = T.xlim;
    yl    = T.ylim;
    R     = [cosd(theta) -sind(theta); sind(theta) cosd(theta)];

else
    % ---- derive a new transformation ----
    % coordinates of valid cells (cell centers)
    [X,Y] = getcoordinates(DEM,'matrix');
    if options.cliptomask
        if isempty(options.mask)
            MASK = ~isnan(DEM.Z);
        else
            MASK = options.mask;
            validatealignment(DEM,MASK)
            MASK = MASK.Z>0;
        end
        xy = [X(MASK) Y(MASK)];
    else
        xy = [X(:) Y(:)];
    end
    clear X Y

    % angle and origin (pivot)
    if isnan(options.theta)
        T0    = pcatransform(xy);
        theta = T0.theta;
        o     = T0.origin;
    else
        theta = options.theta;
        if any(isnan(options.o))
            o = [mean(xlim0) mean(ylim0)];   % rotate about the DEM center
        else
            o = options.o;
        end
    end

    R = [cosd(theta) -sind(theta); sind(theta) cosd(theta)];

    % output extent from the rotated valid cells, padded by one cell
    pn = (xy - o)*R.';
    xl = [min(pn(:,1)) max(pn(:,1))] + [-1 1]*cs;
    yl = [min(pn(:,2)) max(pn(:,2))] + [-1 1]*cs;
    clear xy pn

    % move the origin to the lower left corner of the output grid
    shift = [xl(1) yl(1)];
    xl    = xl - shift(1);      % -> [0 width]
    yl    = yl - shift(2);      % -> [0 height]

    % snap to multiples of the cell size
    xl = cs*[floor(xl(1)/cs) ceil(xl(2)/cs)];
    yl = cs*[floor(yl(1)/cs) ceil(yl(2)/cs)];
end

% translation: pivot -> (0,0), then shift to the lower left corner
t = -(R*o(:)).' - shift;

% target grid, row 1 = north like DEM.georef
Rtarget = maprefcells(xl,yl,cs,cs,'ColumnsStartFrom','north');

% ---- warp in the y' = -y frame (imref2d: y increases with row index) ----
F     = [1 0; 0 -1];
Tflip = rigidtform2d(-theta,(F*t(:)).');
R1 = imref2d(DEM.size, xlim0, -fliplr(ylim0));
R2 = imref2d(Rtarget.RasterSize, Rtarget.XWorldLimits, ...
             -fliplr(Rtarget.YWorldLimits));

Znew = imwarp(DEM.Z,R1,Tflip,options.method,...
        'OutputView',R2,'FillValues',nan(1,class(DEM.Z)));

DEMr = GRIDobj(Znew,Rtarget);

% transformation structure
T = struct('theta',theta,'origin',o,'shift',shift,'R',R,...
           'xlim',xl,'ylim',yl);
end


function T = pcatransform(xy)
%PCATRANSFORM Rotation and translation from PCA of point coordinates
%
%     T = pcatransform(xy)      xy: n-by-2 matrix of x,y coordinates
%
% Output (structure)
%     T.origin   centroid of the points (becomes 0,0)
%     T.R        2x2 rotation matrix, counterclockwise: pn = (p-origin)*R.'
%     T.theta    rotation angle in degrees (counterclockwise)
%     T.M        3x3 homogeneous matrix: [pn 1] = [p 1]*T.M
%     T.Minv     inverse of T.M

[coeff,~,~,~,~,mu] = pca(xy);   % centers only, no scaling

if det(coeff) < 0
    coeff(:,2) = -coeff(:,2);   % no mirroring
end
if coeff(1,1) < 0
    coeff = -coeff;             % PC1 along +x, angle within +-90 degrees
end

T.origin = mu;
T.R      = coeff.';             % same convention as rotategrid
T.theta  = atan2d(coeff(1,2),coeff(1,1));
T.M      = [coeff,        [0;0];
            -mu*coeff,     1   ];
T.Minv   = inv(T.M);
end