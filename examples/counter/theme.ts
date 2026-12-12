import { context } from "nsh";

export interface Theme {
  bg: string;
  cardBg: string;
  border: string;
  text: string;
  muted: string;
  accent: string;
  accentHover: string;
  accentActive: string;
  secondary: string;
  secondaryHover: string;
  secondaryActive: string;
  inputBg: string;
  bannerBg: string;
  bannerBorder: string;
  bannerText: string;
}

export const LIGHT: Theme = {
  bg: "#F8FAFC",
  cardBg: "#FFFFFF",
  border: "#E2E8F0",
  text: "#0F172A",
  muted: "#64748B",
  accent: "#2563EB",
  accentHover: "#1D4ED8",
  accentActive: "#1E40AF",
  secondary: "#F1F5F9",
  secondaryHover: "#E2E8F0",
  secondaryActive: "#CBD5E1",
  inputBg: "#F8FAFC",
  bannerBg: "#ECFDF5",
  bannerBorder: "#6EE7B7",
  bannerText: "#065F46",
};

export const DARK: Theme = {
  bg: "#0B1120",
  cardBg: "#111827",
  border: "#1F2937",
  text: "#F8FAFC",
  muted: "#94A3B8",
  accent: "#3B82F6",
  accentHover: "#2563EB",
  accentActive: "#1D4ED8",
  secondary: "#1F2937",
  secondaryHover: "#374151",
  secondaryActive: "#4B5563",
  inputBg: "#0F172A",
  bannerBg: "#064E3B",
  bannerBorder: "#10B981",
  bannerText: "#D1FAE5",
};

export const CurrentTheme = context<Theme>(LIGHT);
