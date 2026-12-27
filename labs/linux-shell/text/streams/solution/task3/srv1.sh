cat > /usr/local/bin/greet <<'END'
#!/bin/sh
# greet: says hello to the name it is given
echo "Hello, $1"
END
chmod 755 /usr/local/bin/greet
