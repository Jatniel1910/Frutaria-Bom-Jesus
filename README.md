# BOM FRUTARIA: como colocar no ar

Faça no computador. Os nomes dos botões podem mudar um pouco.

## 1. Banco de dados (Supabase)
1. Crie uma conta em supabase.com e um projeto novo. Escolha a região de São Paulo e guarde a senha do banco.
2. Em SQL Editor, cole todo o conteúdo de `banco.sql` e clique em Run.
3. Em Authentication, nas opções do login por e-mail, desligue "Confirm email".
4. Nas configurações do projeto, copie a URL e a chave pública ("anon" ou "publishable").
   Nunca use nem envie a chave secreta ("service_role" ou "secret").
5. Cole os dois valores em `config.js`.

## 2. Site (GitHub Pages)
1. Crie uma conta em github.com e um repositório chamado `bom-frutaria`.
   No plano gratuito o repositório precisa ser público. Nele fica só o programa: nenhum dado da loja.
2. Envie todos os arquivos desta pasta.
3. Em Settings > Pages, escolha publicar a partir da branch `main`.
4. O GitHub mostra o link do app.

## 3. Primeira entrada
1. Abra o link e crie a SUA conta antes de mandar para qualquer pessoa.
   A primeira conta criada vira a dona do app.
2. Em Acessos > Trazer dados do app antigo, escolha o arquivo de dados.
   Nunca envie esse arquivo para o GitHub: ele tem salários e vendas.
3. Mande o link para a equipe. Cada pessoa cria a conta dela e espera a sua liberação em Acessos.

## Atualizações
Trocar os arquivos do site atualiza o app no mesmo link. Os dados ficam no banco e não são apagados.
Se `banco.sql` mudar, execute de novo no SQL Editor.
