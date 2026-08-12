FROM nginx:alpine

# Force Docker layer cache busting for Cross-Platform Byte-Based Media Engine
ARG BUILD_DATE=2026-08-12_20:07:00
LABEL build_date="${BUILD_DATE}"

COPY build/web /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
