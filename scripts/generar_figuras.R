library(ggplot2)
library(dplyr)
library(tidyr)
library(ggpubr)

args <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args, value = TRUE)
script_path <- if (length(file_arg) > 0) {
  normalizePath(sub("^--file=", "", file_arg[1]))
} else {
  normalizePath(getwd())
}

project_root <- normalizePath(file.path(dirname(script_path), ".."))
results_dir <- file.path(project_root, "no_articulo", "results")
fig_dir <- file.path(project_root, "figures")

if (!dir.exists(fig_dir)) dir.create(fig_dir, recursive = TRUE)

find_latest_dfe_dir <- function(roots) {
  candidates <- unlist(lapply(roots, function(r) {
    if (!dir.exists(r)) return(character(0))
    list.dirs(r, recursive = FALSE, full.names = TRUE)
  }), use.names = FALSE)
  candidates <- unique(candidates[grepl("results_run_", basename(candidates))])
  if (length(candidates) == 0) return(NA_character_)
  dfe_dirs <- file.path(candidates, "dfe")
  ok <- file.exists(file.path(dfe_dirs, "run_summary_dfe.txt"))
  dfe_dirs <- dfe_dirs[ok]
  if (length(dfe_dirs) == 0) return(NA_character_)
  dfe_dirs[which.max(file.info(dfe_dirs)$mtime)]
}

dfe_dir <- find_latest_dfe_dir(c(project_root, file.path(project_root, "no_articulo")))

find_latest_run_dir <- function(roots) {
  candidates <- unlist(lapply(roots, function(r) {
    if (!dir.exists(r)) return(character(0))
    list.dirs(r, recursive = FALSE, full.names = TRUE)
  }), use.names = FALSE)
  candidates <- unique(candidates[grepl("results_run_", basename(candidates))])
  if (length(candidates) == 0) return(NA_character_)
  candidates[which.max(file.info(candidates)$mtime)]
}

run_dir <- find_latest_run_dir(c(project_root, file.path(project_root, "no_articulo")))

scenarios <- c("baseline", "invasion", "eutanasia80", "extract30yr")
scenario_labels <- c(
  "Sin manejo (baseline)",
  "Metapoblacion (7 grupos)",
  "Pulso P1 (40 en 2026 + 40 en 2027)",
  "Extraccion (30/año)"
)

all_data <- data.frame()
for (scn in scenarios) {
  files <- list.files(results_dir, pattern = paste0("^", scn, "_rep[0-9]+\\.tsv$"), full.names = TRUE)
  if (length(files) == 0) next
  for (f in files) {
    d <- read.delim(f, header = TRUE, stringsAsFactors = FALSE)
    d$scenario <- scn
    d$replica <- as.integer(gsub(".*_rep([0-9]+)\\.tsv$", "\\1", basename(f)))
    all_data <- bind_rows(all_data, d)
  }
}

if (nrow(all_data) == 0) {
  stop("No hay datos demograficos en results/.")
}

all_data <- all_data %>%
  filter(year >= 1994, year <= 2070) %>%
  mutate(scenario = factor(scenario, levels = scenarios, labels = scenario_labels))

n_rep <- dplyr::n_distinct(all_data$replica)

summary_data <- all_data %>%
  group_by(scenario, year) %>%
  summarise(
    N_mean = mean(N_total, na.rm = TRUE),
    N_sd = sd(N_total, na.rm = TRUE),
    N_q05 = quantile(N_total, 0.05, na.rm = TRUE),
    N_q95 = quantile(N_total, 0.95, na.rm = TRUE),
    .groups = "drop"
  )

obs_data <- data.frame(
  year = c(1993, 2020, 2021),
  N = c(4, 98, 181),
  label = c("Fundadores", "Castelblanco 2021", "Censo 2021-22")
)

p1 <- ggplot(summary_data, aes(x = year, y = N_mean, color = scenario, fill = scenario)) +
  geom_ribbon(aes(ymin = N_q05, ymax = N_q95), alpha = 0.15, color = NA) +
  geom_line(linewidth = 0.75) +
  geom_point(data = obs_data, aes(x = year, y = N), inherit.aes = FALSE,
             shape = 18, size = 2.8, color = "#333333") +
  geom_vline(xintercept = 2026, linetype = "dashed", color = "gray50", linewidth = 0.4) +
  scale_color_manual(values = c("#00BF63", "#0072B2", "#E69F00", "#D55E00")) +
  scale_fill_manual(values = c("#00BF63", "#0072B2", "#E69F00", "#D55E00")) +
  labs(
    x = "Año", y = "Poblacion total (N)",
    title = "Proyecciones poblacionales por escenario",
    subtitle = paste0("Modelo nonWF + TSR | ", n_rep, " replicas por escenario | IC 90%")
  ) +
  theme_bw(base_size = 10) +
  theme(legend.position = "bottom", legend.title = element_blank())

ggsave(file.path(fig_dir, "fig1_trayectorias.pdf"), p1, width = 7.6, height = 5)
ggsave(file.path(fig_dir, "fig1_trayectorias.png"), p1, width = 7.6, height = 5, dpi = 300)

sex_summary <- all_data %>%
  filter(scenario == "Sin manejo (baseline)") %>%
  select(year, replica, N_males, N_females) %>%
  pivot_longer(cols = c(N_males, N_females), names_to = "sex", values_to = "N") %>%
  mutate(sex = ifelse(sex == "N_males", "Machos", "Hembras")) %>%
  group_by(year, sex) %>%
  summarise(
    N_mean = mean(N, na.rm = TRUE),
    N_q05 = quantile(N, 0.05, na.rm = TRUE),
    N_q95 = quantile(N, 0.95, na.rm = TRUE),
    .groups = "drop"
  )

p2 <- ggplot(sex_summary, aes(x = year, y = N_mean, color = sex, fill = sex)) +
  geom_ribbon(aes(ymin = N_q05, ymax = N_q95), alpha = 0.15, color = NA) +
  geom_line(linewidth = 0.75) +
  scale_color_manual(values = c("#E69F00", "#00BF63")) +
  scale_fill_manual(values = c("#E69F00", "#00BF63")) +
  labs(x = "Año", y = "Individuos", title = "Estructura sexual - baseline",
       subtitle = paste0(n_rep, " replicas | IC 90%")) +
  theme_bw(base_size = 10) +
  theme(legend.position = "bottom", legend.title = element_blank())

ggsave(file.path(fig_dir, "fig2_estructura_sexual.pdf"), p2, width = 7, height = 4.5)
ggsave(file.path(fig_dir, "fig2_estructura_sexual.png"), p2, width = 7, height = 4.5, dpi = 300)

rate_data <- summary_data %>%
  filter(scenario == "Sin manejo (baseline)") %>%
  arrange(year) %>%
  mutate(r_annual = log(N_mean / lag(N_mean))) %>%
  filter(!is.na(r_annual), is.finite(r_annual))

p3 <- ggplot(rate_data, aes(x = year, y = r_annual)) +
  geom_line(color = "#00BF63", linewidth = 0.75) +
  geom_hline(yintercept = 0.115, linetype = "dashed", color = "#D55E00", linewidth = 0.6) +
  labs(x = "Año", y = "r anual", title = "Tasa de crecimiento (baseline)") +
  theme_bw(base_size = 10)

ggsave(file.path(fig_dir, "fig3_tasa_crecimiento.pdf"), p3, width = 7, height = 4.5)
ggsave(file.path(fig_dir, "fig3_tasa_crecimiento.png"), p3, width = 7, height = 4.5, dpi = 300)

key_years <- c(2020, 2025, 2030, 2040, 2050, 2060, 2070)
bar_data <- summary_data %>%
  filter(year %in% key_years) %>%
  mutate(year = factor(year))

p4 <- ggplot(bar_data, aes(x = year, y = N_mean, fill = scenario)) +
  geom_col(position = position_dodge(0.8), width = 0.7) +
  geom_errorbar(aes(ymin = pmax(0, N_mean - N_sd), ymax = N_mean + N_sd),
                position = position_dodge(0.8), width = 0.25) +
  scale_fill_manual(values = c("#00BF63", "#0072B2", "#E69F00", "#D55E00")) +
  labs(x = "Año", y = "Poblacion (media +/- DE)",
       title = "Comparacion de escenarios") +
  theme_bw(base_size = 10) +
  theme(legend.position = "bottom", legend.title = element_blank())

ggsave(file.path(fig_dir, "fig4_comparacion_escenarios.pdf"), p4, width = 7.8, height = 5)
ggsave(file.path(fig_dir, "fig4_comparacion_escenarios.png"), p4, width = 7.8, height = 5, dpi = 300)

if (!is.na(dfe_dir)) {
  dfe_files <- list.files(dfe_dir, pattern = "^(DFE|NEUTRAL)_rep[0-9]+\\.tsv$", full.names = TRUE)
  dfe_data <- data.frame()
  for (f in dfe_files) {
    d <- read.delim(f, header = TRUE, stringsAsFactors = FALSE)
    d$mode <- ifelse(grepl("^DFE_", basename(f)), "DFE", "Neutral")
    d$replica <- as.integer(gsub(".*_rep([0-9]+)\\.tsv$", "\\1", basename(f)))
    dfe_data <- bind_rows(dfe_data, d)
  }

  dfe_traj <- dfe_data %>%
    filter(year >= 1994, year <= 2070) %>%
    group_by(mode, year) %>%
    summarise(
      He_mean = mean(He, na.rm = TRUE),
      He_q05 = quantile(He, 0.05, na.rm = TRUE),
      He_q95 = quantile(He, 0.95, na.rm = TRUE),
      load_mean = mean(load_mean, na.rm = TRUE),
      load_q05 = quantile(load_mean, 0.05, na.rm = TRUE),
      load_q95 = quantile(load_mean, 0.95, na.rm = TRUE),
      .groups = "drop"
    )

  p5a <- ggplot(dfe_traj, aes(x = year, y = He_mean, color = mode, fill = mode)) +
    geom_ribbon(aes(ymin = He_q05, ymax = He_q95), alpha = 0.15, color = NA) +
    geom_line(linewidth = 0.75) +
    scale_color_manual(values = c("DFE" = "#D55E00", "Neutral" = "#0072B2")) +
    scale_fill_manual(values = c("DFE" = "#D55E00", "Neutral" = "#0072B2")) +
    labs(x = "Año", y = "He", title = "Heterocigosidad esperada") +
    theme_bw(base_size = 10) +
    theme(legend.position = "bottom", legend.title = element_blank())

  p5b <- ggplot(dfe_traj, aes(x = year, y = load_mean, color = mode, fill = mode)) +
    geom_ribbon(aes(ymin = load_q05, ymax = load_q95), alpha = 0.15, color = NA) +
    geom_line(linewidth = 0.75) +
    scale_color_manual(values = c("DFE" = "#D55E00", "Neutral" = "#0072B2")) +
    scale_fill_manual(values = c("DFE" = "#D55E00", "Neutral" = "#0072B2")) +
    labs(x = "Año", y = "Carga genetica media", title = "Carga genetica") +
    theme_bw(base_size = 10) +
    theme(legend.position = "bottom", legend.title = element_blank())

  p5 <- ggarrange(p5a, p5b, ncol = 1, heights = c(1, 1))
  ggsave(file.path(fig_dir, "fig5_dfe_dinamica.pdf"), p5, width = 7.2, height = 8)
  ggsave(file.path(fig_dir, "fig5_dfe_dinamica.png"), p5, width = 7.2, height = 8, dpi = 300)

  dfe_2070 <- dfe_data %>%
    filter(year == 2070) %>%
    select(mode, replica, He, load_mean)

  p6 <- ggplot(dfe_2070, aes(x = mode, y = He, fill = mode)) +
    geom_boxplot(alpha = 0.75, outlier.size = 0.8) +
    scale_fill_manual(values = c("DFE" = "#D55E00", "Neutral" = "#0072B2")) +
    labs(x = "Modo", y = "He en 2070", title = "Distribucion final de He (2070)") +
    theme_bw(base_size = 10) +
    theme(legend.position = "none")

  ggsave(file.path(fig_dir, "fig6_dfe_comparacion.pdf"), p6, width = 6.8, height = 4.8)
  ggsave(file.path(fig_dir, "fig6_dfe_comparacion.png"), p6, width = 6.8, height = 4.8, dpi = 300)
}

years_table <- c(2020, 2025, 2030, 2040, 2050, 2060, 2070)
tabla_escenarios <- summary_data %>%
  filter(year %in% years_table) %>%
  select(scenario, year, N_mean, N_sd) %>%
  arrange(year, scenario)
write.csv(tabla_escenarios, file.path(fig_dir, "tabla_escenarios.csv"), row.names = FALSE)

if (!is.na(run_dir)) {
  sens_k_dir <- file.path(run_dir, "sens_k")
  sens_mort_dir <- file.path(run_dir, "sens_mort")

  if (dir.exists(sens_k_dir)) {
    k_levels <- c(1000, 1500, 2000)
    k_data <- data.frame()
    for (K in k_levels) {
      files <- list.files(sens_k_dir, pattern = paste0("^K", K, "_rep[0-9]+\\.tsv$"), full.names = TRUE)
      if (length(files) == 0) next
      for (f in files) {
        d <- read.delim(f, header = TRUE, stringsAsFactors = FALSE)
        d$K <- as.factor(K)
        d$replica <- as.integer(gsub(".*_rep([0-9]+)\\.tsv$", "\\1", basename(f)))
        k_data <- bind_rows(k_data, d)
      }
    }

    if (nrow(k_data) > 0) {
      k_summary <- k_data %>%
        filter(year >= 1994, year <= 2070) %>%
        group_by(K, year) %>%
        summarise(
          N_mean = mean(N_total, na.rm = TRUE),
          N_q05 = quantile(N_total, 0.05, na.rm = TRUE),
          N_q95 = quantile(N_total, 0.95, na.rm = TRUE),
          .groups = "drop"
        )

      obs_2021 <- data.frame(year = 2021, N = 181)

      pk <- ggplot(k_summary, aes(x = year, y = N_mean, color = K, fill = K)) +
        geom_ribbon(aes(ymin = N_q05, ymax = N_q95), alpha = 0.15, color = NA) +
        geom_line(linewidth = 0.75) +
        geom_point(data = obs_2021, aes(x = year, y = N), inherit.aes = FALSE,
                   shape = 18, size = 2.8, color = "#333333") +
        labs(
          x = "Año", y = "Poblacion total (N)",
          title = "Sensibilidad de K (baseline)",
          subtitle = "IC 90% (P5--P95) | 50 replicas por nivel"
        ) +
        theme_bw(base_size = 10) +
        theme(legend.position = "bottom", legend.title = element_blank())

      ggsave(file.path(fig_dir, "fig6_sensibilidad_K.pdf"), pk, width = 7.2, height = 4.8)
      ggsave(file.path(fig_dir, "fig6_sensibilidad_K.png"), pk, width = 7.2, height = 4.8, dpi = 300)

      tabla_k <- k_summary %>%
        filter(year %in% c(2025, 2030, 2040, 2050, 2060, 2070)) %>%
        select(K, year, N_mean) %>%
        arrange(year, K)
      write.csv(tabla_k, file.path(fig_dir, "tabla_sensibilidad_K.csv"), row.names = FALSE)
    }
  }

  if (dir.exists(sens_mort_dir)) {
    mort_tags <- c("mort028031", "mort020022", "mort015017")
    mort_labels <- c("0.28/0.31", "0.20/0.22", "0.15/0.17")
    mort_map <- setNames(mort_labels, mort_tags)

    mort_data <- data.frame()
    for (tag in mort_tags) {
      files <- list.files(sens_mort_dir, pattern = paste0("^", tag, "_rep[0-9]+\\.tsv$"), full.names = TRUE)
      if (length(files) == 0) next
      for (f in files) {
        d <- read.delim(f, header = TRUE, stringsAsFactors = FALSE)
        d$mortality <- mort_map[[tag]]
        d$replica <- as.integer(gsub(".*_rep([0-9]+)\\.tsv$", "\\1", basename(f)))
        mort_data <- bind_rows(mort_data, d)
      }
    }

    if (nrow(mort_data) > 0) {
      tabla_mort <- mort_data %>%
        filter(year %in% c(2020, 2025, 2030, 2040, 2050)) %>%
        group_by(mortality, year) %>%
        summarise(
          N_mean = mean(N_total, na.rm = TRUE),
          N_sd = sd(N_total, na.rm = TRUE),
          .groups = "drop"
        ) %>%
        arrange(year, mortality)
      write.csv(tabla_mort, file.path(fig_dir, "tabla_mortalidad.csv"), row.names = FALSE)
    }
  }
}

if (!is.na(dfe_dir)) {
  dfe_files <- list.files(dfe_dir, pattern = "^(DFE|NEUTRAL)_rep[0-9]+\\.tsv$", full.names = TRUE)
  dfe_data <- data.frame()
  for (f in dfe_files) {
    d <- read.delim(f, header = TRUE, stringsAsFactors = FALSE)
    d$mode <- ifelse(grepl("^DFE_", basename(f)), "DFE", "Neutral")
    dfe_data <- bind_rows(dfe_data, d)
  }
  dfe_resumen <- dfe_data %>%
    filter(year %in% c(2020, 2070)) %>%
    group_by(mode, year) %>%
    summarise(
      He_mean = mean(He, na.rm = TRUE),
      He_sd = sd(He, na.rm = TRUE),
      load_mean = mean(load_mean, na.rm = TRUE),
      load_sd = sd(load_mean, na.rm = TRUE),
      .groups = "drop"
    )
  write.csv(dfe_resumen, file.path(fig_dir, "tabla_dfe.csv"), row.names = FALSE)
}

