FROM nginx:alpine

# Force Docker layer cache busting for updated Web History Sync & Ephemeral Session Policy
ARG BUILD_DATE=2026-12-09_09:20:00
LABEL build_date="${BUILD_DATE}"

COPY build/web /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
