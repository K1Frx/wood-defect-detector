%% ============================
% KLASYFIKACJA NOWYCH OBRAZÓW - MULTILABEL
% Wykorzystuje wytrenowane modele (Binary Relevance + Per-Region)
% ============================

clear all; close all; clc;

%% ============================
% WCZYTANIE MODELU
% ============================

fprintf('📂 Wczytywanie modeli...\n');

if ~isfile('trained_classifier.mat')
    error('❌ Brak pliku trained_classifier.mat! Najpierw uruchom wood_defect_classifier.m');
end

loaded = load('trained_classifier.mat');

% Modele
region_model = loaded.best_region_model;
knot_model = loaded.knot_model;
crack_model = loaded.crack_model;
resin_model = loaded.resin_model;
feature_mean = loaded.feature_mean;
feature_std = loaded.feature_std;
class_names = loaded.class_names;

fprintf('✅ Model per-region: %s\n', loaded.best_region_name);
fprintf('✅ Modele multilabel: Binary Relevance (knot, crack, resin)\n');

%% ============================
% PARAMETRY DETEKCJI
% ============================

MIN_AREA = 300;              % minimalne pole defektu
MAX_AREA = 100000;           % maksymalne pole defektu
MARGIN_LEFT = 200;           % margines od lewej krawędzi
MARGIN_RIGHT = 200;          % margines od prawej krawędzi
MARGIN_TOP = 30;             % margines od góry
MARGIN_BOTTOM = 30;          % margines od dołu

%% ============================
% WCZYTANIE OBRAZU
% ============================

% Możesz zmienić ścieżkę do obrazu
img_path = './dataset/img/166900036.bmp';

fprintf('\n📷 Wczytywanie obrazu: %s\n', img_path);

if ~isfile(img_path)
    error('❌ Nie znaleziono obrazu: %s', img_path);
end

img = imread(img_path);
gray = rgb2gray(img);
hsv = rgb2hsv(img);

[img_h, img_w, ~] = size(img);

%% ============================
% PREPROCESSING
% ============================

% Filtracja szumu
blur = medfilt2(gray, [5 5]);

% Progowanie Otsu
thresh_level = graythresh(blur);
thresh = imbinarize(blur, thresh_level);
thresh = imcomplement(thresh);

%% ============================
% MASKA ROI (usuwanie krawędzi)
% ============================

mask_roi = false(img_h, img_w);
mask_roi(MARGIN_TOP+1:img_h-MARGIN_BOTTOM, MARGIN_LEFT+1:img_w-MARGIN_RIGHT) = true;

thresh = thresh & mask_roi;

%% ============================
% MORFOLOGIA
% ============================

se = strel('disk', 3);
opening = imopen(thresh, se);
closing = imclose(opening, se);
filled = imfill(closing, 'holes');

%% ============================
% WYKRYWANIE REGIONÓW KANDYDATÓW
% ============================

[labeled, num_regions] = bwlabel(filled);

fprintf('🔍 Znaleziono %d potencjalnych regionów\n', num_regions);

%% ============================
% KLASYFIKACJA KAŻDEGO REGIONU + ZBIERANIE CECH
% ============================

result_img = img;
detected_defects = struct('class', {}, 'bbox', {});
all_region_features = [];

% Kolory dla klas
colors = struct();
colors.knot = [255, 0, 0];      % Czerwony
colors.crack = [0, 0, 255];     % Niebieski
colors.resin = [0, 255, 0];     % Zielony

for i = 1:num_regions
    region = (labeled == i);
    
    % Właściwości regionu
    stats = regionprops(region, 'Area', 'BoundingBox');
    
    if isempty(stats)
        continue;
    end
    
    area = stats.Area;
    
    % Filtrowanie po rozmiarze
    if area < MIN_AREA || area > MAX_AREA
        continue;
    end
    
    % Bounding box [x, y, width, height]
    bbox = stats.BoundingBox;
    x1 = max(1, floor(bbox(1)));
    y1 = max(1, floor(bbox(2)));
    x2 = min(img_w, ceil(bbox(1) + bbox(3)));
    y2 = min(img_h, ceil(bbox(2) + bbox(4)));
    
    % Pomijaj zbyt małe ROI
    if (x2 - x1) < 10 || (y2 - y1) < 10
        continue;
    end
    
    % Wyodrębnij ROI
    roi_gray = gray(y1:y2, x1:x2);
    roi_rgb = img(y1:y2, x1:x2, :);
    roi_hsv = hsv(y1:y2, x1:x2, :);
    
    % Ekstrahuj cechy
    features = extract_features(roi_gray, roi_rgb, roi_hsv);
    all_region_features = [all_region_features; features];
    
    % Normalizacja (używając parametrów z treningu)
    features_norm = (features - feature_mean) ./ feature_std;
    features_norm(isnan(features_norm)) = 0;
    features_norm(isinf(features_norm)) = 0;
    
    % Klasyfikacja per-region
    try
        predicted_class = predict(region_model, features_norm);
        
        % Konwersja na string
        if iscategorical(predicted_class)
            class_name = char(predicted_class);
        else
            class_name = predicted_class{1};
        end
        
        % Zapisz wykryty defekt
        defect.class = class_name;
        defect.bbox = [x1, y1, x2, y2];
        detected_defects(end+1) = defect;
        
        % Rysuj ramkę
        color = colors.(class_name);
        result_img = draw_rectangle(result_img, x1, y1, x2-x1, y2-y1, color);
        
        % Dodaj etykietę
        result_img = insertText(result_img, [x1, max(1, y1-20)], ...
                               sprintf('%s', upper(class_name)), ...
                               'FontSize', 14, 'TextColor', color, 'BoxOpacity', 0);
        
    catch ME
        fprintf('⚠️ Błąd klasyfikacji regionu %d: %s\n', i, ME.message);
    end
end

%% ============================
% MULTILABEL KLASYFIKACJA CAŁEGO OBRAZU
% ============================

fprintf('\n🏷️ MULTILABEL KLASYFIKACJA OBRAZU:\n');
fprintf('%s\n', repmat('=', 1, 50));

image_labels = {};

if ~isempty(all_region_features)
    % Agregacja cech (mean, max, std)
    img_feat_mean = mean(all_region_features, 1);
    img_feat_max = max(all_region_features, [], 1);
    if size(all_region_features, 1) > 1
        img_feat_std = std(all_region_features, 0, 1);
    else
        img_feat_std = zeros(1, size(all_region_features, 2));
    end
    
    aggregated_features = [img_feat_mean, img_feat_max, img_feat_std];
    
    % Normalizacja
    agg_norm = (aggregated_features - mean(aggregated_features)) ./ (std(aggregated_features) + eps);
    agg_norm(isnan(agg_norm)) = 0;
    agg_norm(isinf(agg_norm)) = 0;
    
    % Predykcje binarne (Binary Relevance)
    
    % KNOT
    if ~isempty(knot_model)
        try
            has_knot = predict(knot_model, agg_norm);
            if has_knot
                image_labels{end+1} = 'KNOT';
                fprintf('  ✓ KNOT (sęk) - WYKRYTO\n');
            else
                fprintf('  ✗ KNOT (sęk) - brak\n');
            end
        catch
            fprintf('  ⚠️ KNOT - błąd predykcji\n');
        end
    end
    
    % CRACK
    if ~isempty(crack_model)
        try
            has_crack = predict(crack_model, agg_norm);
            if has_crack
                image_labels{end+1} = 'CRACK';
                fprintf('  ✓ CRACK (pęknięcie) - WYKRYTO\n');
            else
                fprintf('  ✗ CRACK (pęknięcie) - brak\n');
            end
        catch
            fprintf('  ⚠️ CRACK - błąd predykcji\n');
        end
    end
    
    % RESIN
    if ~isempty(resin_model)
        try
            has_resin = predict(resin_model, agg_norm);
            if has_resin
                image_labels{end+1} = 'RESIN';
                fprintf('  ✓ RESIN (żywica) - WYKRYTO\n');
            else
                fprintf('  ✗ RESIN (żywica) - brak\n');
            end
        catch
            fprintf('  ⚠️ RESIN - błąd predykcji\n');
        end
    end
else
    fprintf('  Brak wykrytych regionów - nie można dokonać klasyfikacji multilabel\n');
end

%% ============================
% WYNIK KOŃCOWY
% ============================

figure('Position', [100, 100, 1400, 600]);
imshow(result_img);

% Tytuł z etykietami multilabel
if ~isempty(image_labels)
    title_text = sprintf('Wykryte defekty: %s | Plik: %s', strjoin(image_labels, ', '), img_path);
else
    title_text = sprintf('Brak defektów | Plik: %s', img_path);
end
title(title_text, 'Interpreter', 'none', 'FontSize', 14);

% Podsumowanie per-region
fprintf('\n📊 DEFEKTY PER-REGION:\n');
fprintf('%s\n', repmat('=', 1, 50));

if isempty(detected_defects)
    fprintf('  Nie wykryto żadnych defektów.\n');
else
    % Liczenie per klasa
    classes = {detected_defects.class};
    unique_classes = unique(classes);
    
    for k = 1:length(unique_classes)
        count = sum(strcmp(classes, unique_classes{k}));
        fprintf('  🔹 %s: %d region(ów)\n', upper(unique_classes{k}), count);
    end
    
    fprintf('\n📋 Szczegóły:\n');
    fprintf('%-5s %-10s %-30s\n', 'ID', 'Klasa', 'BoundingBox [x1,y1,x2,y2]');
    fprintf('%s\n', repmat('-', 1, 50));
    
    for k = 1:length(detected_defects)
        d = detected_defects(k);
        fprintf('%-5d %-10s [%d, %d, %d, %d]\n', k, upper(d.class), ...
                d.bbox(1), d.bbox(2), d.bbox(3), d.bbox(4));
    end
end

% Legenda
fprintf('\n🎨 Legenda kolorów:\n');
fprintf('  🔴 Czerwony = sęk (KNOT)\n');
fprintf('  🔵 Niebieski = pęknięcie (CRACK)\n');
fprintf('  🟢 Zielony = żywica (RESIN)\n');

%% ============================
% FUNKCJA RYSOWANIA PROSTOKĄTA
% ============================

function img_out = draw_rectangle(img, x, y, w, h, color)
    img_out = img;
    thickness = 3;
    
    x1 = max(1, x);
    y1 = max(1, y);
    x2 = min(size(img, 2), x + w);
    y2 = min(size(img, 1), y + h);
    
    % Górna krawędź
    for t = 0:thickness-1
        if y1 + t <= size(img, 1)
            img_out(y1 + t, x1:x2, 1) = color(1);
            img_out(y1 + t, x1:x2, 2) = color(2);
            img_out(y1 + t, x1:x2, 3) = color(3);
        end
    end
    
    % Dolna krawędź
    for t = 0:thickness-1
        if y2 - t >= 1
            img_out(y2 - t, x1:x2, 1) = color(1);
            img_out(y2 - t, x1:x2, 2) = color(2);
            img_out(y2 - t, x1:x2, 3) = color(3);
        end
    end
    
    % Lewa krawędź
    for t = 0:thickness-1
        if x1 + t <= size(img, 2)
            img_out(y1:y2, x1 + t, 1) = color(1);
            img_out(y1:y2, x1 + t, 2) = color(2);
            img_out(y1:y2, x1 + t, 3) = color(3);
        end
    end
    
    % Prawa krawędź
    for t = 0:thickness-1
        if x2 - t >= 1
            img_out(y1:y2, x2 - t, 1) = color(1);
            img_out(y1:y2, x2 - t, 2) = color(2);
            img_out(y1:y2, x2 - t, 3) = color(3);
        end
    end
end

%% ============================
% FUNKCJA EKSTRAKCJI CECH
% (MUSI być identyczna jak w wood_defect_classifier.m!)
% ============================

function features = extract_features(roi_gray, roi_rgb, roi_hsv)
    features = [];
    
    [h, w] = size(roi_gray);
    area = h * w;
    aspect_ratio = w / max(h, 1);
    
    % WAŻNE: aspect ratio w obie strony (dla pęknięć pionowych i poziomych)
    aspect_ratio_inv = h / max(w, 1);
    aspect_ratio_max = max(aspect_ratio, aspect_ratio_inv);
    
    features = [features, area, aspect_ratio, aspect_ratio_inv, aspect_ratio_max];
    
    % ============================
    % CECHY INTENSYWNOŚCI (SKALA SZAROŚCI)
    % ============================
    
    gray_vec = double(roi_gray(:));
    
    mean_intensity = mean(gray_vec);
    std_intensity = std(gray_vec);
    min_intensity = min(gray_vec);
    max_intensity = max(gray_vec);
    range_intensity = max_intensity - min_intensity;
    median_intensity = median(gray_vec);
    
    p10 = prctile(gray_vec, 10);
    p25 = prctile(gray_vec, 25);
    p75 = prctile(gray_vec, 75);
    p90 = prctile(gray_vec, 90);
    iqr_intensity = p75 - p25;
    
    skewness_val = skewness(gray_vec);
    kurtosis_val = kurtosis(gray_vec);
    
    % Coefficient of variation
    cv_intensity = std_intensity / (mean_intensity + eps);
    
    features = [features, mean_intensity, std_intensity, min_intensity, max_intensity, ...
                range_intensity, median_intensity, p10, p25, p75, p90, iqr_intensity, ...
                skewness_val, kurtosis_val, cv_intensity];
    
    % ============================
    % CECHY KOLORU (HSV)
    % ============================
    
    H = roi_hsv(:,:,1);
    S = roi_hsv(:,:,2);
    V = roi_hsv(:,:,3);
    
    mean_H = mean(H(:));
    std_H = std(H(:));
    mean_S = mean(S(:));
    std_S = std(S(:));
    mean_V = mean(V(:));
    std_V = std(V(:));
    
    % Histogram Hue (dla wykrywania charakterystycznych kolorów żywicy)
    [h_hist, ~] = histcounts(H(:), 8, 'Normalization', 'probability');
    h_entropy = -sum(h_hist(h_hist > 0) .* log2(h_hist(h_hist > 0) + eps));
    
    features = [features, mean_H, std_H, mean_S, std_S, mean_V, std_V, h_entropy];
    
    % ============================
    % CECHY KOLORU (RGB)
    % ============================
    
    R = double(roi_rgb(:,:,1));
    G = double(roi_rgb(:,:,2));
    B = double(roi_rgb(:,:,3));
    
    mean_R = mean(R(:));
    mean_G = mean(G(:));
    mean_B = mean(B(:));
    std_R = std(R(:));
    std_G = std(G(:));
    std_B = std(B(:));
    
    rg_ratio = mean_R / max(mean_G, 1);
    rb_ratio = mean_R / max(mean_B, 1);
    gb_ratio = mean_G / max(mean_B, 1);
    
    % Różnice kanałów
    rg_diff = mean_R - mean_G;
    rb_diff = mean_R - mean_B;
    
    features = [features, mean_R, mean_G, mean_B, std_R, std_G, std_B, ...
                rg_ratio, rb_ratio, gb_ratio, rg_diff, rb_diff];
    
    % ============================
    % CECHY TEKSTURY (GLCM)
    % ============================
    
    roi_norm = uint8(255 * mat2gray(roi_gray));
    
    if h > 2 && w > 2
        try
            glcm = graycomatrix(roi_norm, 'Offset', [0 1; -1 1; -1 0; -1 -1], ...
                                'NumLevels', 8, 'Symmetric', true);
            stats = graycoprops(glcm, {'Contrast', 'Correlation', 'Energy', 'Homogeneity'});
            
            glcm_contrast = mean(stats.Contrast);
            glcm_correlation = mean(stats.Correlation);
            glcm_energy = mean(stats.Energy);
            glcm_homogeneity = mean(stats.Homogeneity);
            
            % Variance GLCM
            glcm_contrast_std = std(stats.Contrast);
        catch
            glcm_contrast = 0;
            glcm_correlation = 0;
            glcm_energy = 0;
            glcm_homogeneity = 0;
            glcm_contrast_std = 0;
        end
    else
        glcm_contrast = 0;
        glcm_correlation = 0;
        glcm_energy = 0;
        glcm_homogeneity = 0;
        glcm_contrast_std = 0;
    end
    
    features = [features, glcm_contrast, glcm_correlation, glcm_energy, glcm_homogeneity, glcm_contrast_std];
    
    % ============================
    % CECHY KRAWĘDZI - KLUCZOWE DLA PĘKNIĘĆ
    % ============================
    
    if h > 3 && w > 3
        % Gradient Sobela
        [Gx, Gy] = imgradientxy(roi_gray, 'sobel');
        gradient_mag = sqrt(double(Gx).^2 + double(Gy).^2);
        
        mean_gradient = mean(gradient_mag(:));
        std_gradient = std(gradient_mag(:));
        max_gradient = max(gradient_mag(:));
        
        % Kierunek gradientu - ważny dla pęknięć (liniowe)
        gradient_dir = atan2(double(Gy), double(Gx));
        gradient_dir_std = std(gradient_dir(:));
        
        % Detekcja krawędzi Canny
        edges_img = edge(roi_gray, 'Canny');
        edge_density = sum(edges_img(:)) / area;
        
        % Liniowość krawędzi (Hough transform)
        [H_hough, ~, ~] = hough(edges_img);
        max_hough = max(H_hough(:));
        hough_linearity = max_hough / (sum(edges_img(:)) + eps);
    else
        mean_gradient = 0;
        std_gradient = 0;
        max_gradient = 0;
        gradient_dir_std = 0;
        edge_density = 0;
        hough_linearity = 0;
    end
    
    features = [features, mean_gradient, std_gradient, max_gradient, gradient_dir_std, edge_density, hough_linearity];
    
    % ============================
    % CECHY HISTOGRAMU
    % ============================
    
    [hist_counts, ~] = imhist(roi_gray, 16);
    hist_norm = hist_counts / sum(hist_counts);
    
    hist_entropy = -sum(hist_norm(hist_norm > 0) .* log2(hist_norm(hist_norm > 0)));
    hist_uniformity = sum(hist_norm.^2);
    
    % Bimodalność (dla sęków - ciemne na jasnym tle)
    [~, peak_idx] = max(hist_norm);
    hist_bimodality = std(hist_norm);
    
    features = [features, hist_entropy, hist_uniformity, hist_bimodality];
    
    % ============================
    % CECHY MORFOLOGICZNE - KLUCZOWE DLA ROZRÓŻNIENIA
    % ============================
    
    if h > 5 && w > 5
        level = graythresh(roi_gray);
        bw = imbinarize(roi_gray, level);
        
        stats_region = regionprops(bw, 'Area', 'Perimeter', 'Eccentricity', 'Solidity', ...
                                   'Extent', 'MajorAxisLength', 'MinorAxisLength', 'Orientation');
        
        if ~isempty(stats_region)
            [~, max_idx] = max([stats_region.Area]);
            
            bin_area_ratio = stats_region(max_idx).Area / area;
            bin_perimeter = stats_region(max_idx).Perimeter;
            bin_eccentricity = stats_region(max_idx).Eccentricity;  % WAŻNE: pęknięcia mają wysoką
            bin_solidity = stats_region(max_idx).Solidity;          % WAŻNE: sęki mają wysoką
            bin_extent = stats_region(max_idx).Extent;
            bin_major_axis = stats_region(max_idx).MajorAxisLength;
            bin_minor_axis = stats_region(max_idx).MinorAxisLength;
            bin_orientation = stats_region(max_idx).Orientation;
            
            % Okrągłość - KLUCZOWA dla sęków
            if bin_perimeter > 0
                bin_circularity = 4 * pi * stats_region(max_idx).Area / (bin_perimeter^2);
            else
                bin_circularity = 0;
            end
            
            % Stosunek osi - KLUCZOWY dla pęknięć
            axis_ratio = bin_major_axis / (bin_minor_axis + eps);
            
            % Compactness
            compactness = (bin_perimeter^2) / (4 * pi * stats_region(max_idx).Area + eps);
        else
            bin_area_ratio = 0;
            bin_perimeter = 0;
            bin_eccentricity = 0;
            bin_solidity = 0;
            bin_extent = 0;
            bin_major_axis = 0;
            bin_minor_axis = 0;
            bin_orientation = 0;
            bin_circularity = 0;
            axis_ratio = 1;
            compactness = 0;
        end
    else
        bin_area_ratio = 0;
        bin_perimeter = 0;
        bin_eccentricity = 0;
        bin_solidity = 0;
        bin_extent = 0;
        bin_major_axis = 0;
        bin_minor_axis = 0;
        bin_orientation = 0;
        bin_circularity = 0;
        axis_ratio = 1;
        compactness = 0;
    end
    
    features = [features, bin_area_ratio, bin_perimeter, bin_eccentricity, ...
                bin_solidity, bin_extent, bin_major_axis, bin_minor_axis, ...
                bin_orientation, bin_circularity, axis_ratio, compactness];
    
    % ============================
    % CECHY TEKSTURY LOKALNE
    % ============================
    
    if h > 3 && w > 3
        lbp_var = std2(roi_gray);
        
        % Local contrast
        local_std = stdfilt(roi_gray, ones(3));
        local_contrast_mean = mean(local_std(:));
        local_contrast_std = std(local_std(:));
    else
        lbp_var = 0;
        local_contrast_mean = 0;
        local_contrast_std = 0;
    end
    
    features = [features, lbp_var, local_contrast_mean, local_contrast_std];
    
    % Zamień NaN/Inf na 0
    features(isnan(features)) = 0;
    features(isinf(features)) = 0;
end
